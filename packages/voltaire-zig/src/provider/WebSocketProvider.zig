//! JSON-RPC over WebSocket, with subscriptions.
//!
//! A background task reads the connection. When the connection closes, requests
//! in flight fail, subscriptions end, and the task reconnects. Subscriptions do
//! not resume: subscribe again, and fetch what you missed.
//!
//! The provider answers pings but sends none, so it does not notice a peer that
//! disappears without closing the connection until a request fails to send.
//! If requests keep timing out, call `disconnect` and `connect`.

const std = @import("std");
const Provider = @import("Provider.zig");
const Response = @import("Response.zig");
const RpcError = @import("RpcError.zig");
const frame = @import("websocket_frame.zig");
const timeout = @import("timeout.zig");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const WebSocketProvider = @This();

gpa: Allocator,
client: std.http.Client,
uri: std.Uri,
options: Options,
last_id: std.atomic.Value(u64) = .init(0),
/// Background task. Only `connect` and `disconnect` touch it.
task: ?Io.Future(void) = null,
running: std.atomic.Value(bool) = .init(false),
stopping: std.atomic.Value(bool) = .init(false),

/// Guards `connection` and `write_failed` for writers. Only the background
/// task reads from the connection or replaces it.
write_mutex: Io.Mutex = .init,
connection: ?*std.http.Client.Request = null,
write_failed: bool = false,

/// Guards `pending`, `subscriptions` and everything they point to.
mutex: Io.Mutex = .init,
pending: std.AutoHashMapUnmanaged(u64, *Pending) = .empty,
subscriptions: std.StringHashMapUnmanaged(*Subscription) = .empty,

pub const Options = struct {
    /// `ws` or `wss` endpoint. Must outlive the provider.
    url: []const u8,
    /// Extra handshake headers, such as `Authorization`. Must outlive the provider.
    /// Do not offer a subprotocol: the handshake fails if the server selects one.
    headers: []const std.http.Header = &.{},
    /// Time limit for each request, from sending it to its answer, and for the handshake.
    timeout: Io.Duration = .fromSeconds(30),
    reconnect: bool = true,
    reconnect_delay: Io.Duration = .fromSeconds(5),
    /// Consecutive failed attempts before giving up. Zero means no limit.
    max_reconnect_attempts: u32 = 0,
    /// Longest message to accept, in bytes. A longer one closes the connection.
    max_message_size: usize = 128 * 1024 * 1024,
    /// Notifications to hold per subscription. When full, the oldest is dropped.
    max_queued_notifications: usize = 10_000,
};

pub const InitError = std.Uri.ParseError || error{UnsupportedUriScheme};

pub const ConnectError = std.http.Client.RequestError || std.http.Client.Request.ReceiveHeadError ||
    Io.Timeout.Error || Io.ConcurrentError || error{
    WriteFailed,
    /// The server answered, but did not agree to use WebSocket.
    HandshakeRejected,
};

pub const SubscribeError = Provider.RequestError || error{
    /// The node or the transport reported an error.
    RpcError,
    /// The node returned a subscription ID that is not a string.
    InvalidResponse,
};

const Pending = struct {
    /// Subscription to register when the node accepts the request.
    subscription: ?*Subscription,
    done: Io.Event = .unset,
    /// Null after `done` if the connection closed first.
    response: ?Response = null,
};

/// `gpa` must be thread-safe. It holds responses and notifications.
pub fn init(gpa: Allocator, io: Io, options: Options) InitError!WebSocketProvider {
    const uri = try std.Uri.parse(options.url);
    const supported = std.ascii.eqlIgnoreCase(uri.scheme, "ws") or std.ascii.eqlIgnoreCase(uri.scheme, "wss");
    if (!supported) return error.UnsupportedUriScheme;
    return .{ .gpa = gpa, .client = .{ .allocator = gpa, .io = io }, .uri = uri, .options = options };
}

/// Disconnect and free everything. No request may be running, and every
/// subscription must be deinitialized.
pub fn deinit(self: *WebSocketProvider) void {
    self.disconnect();
    self.pending.deinit(self.gpa);
    self.subscriptions.deinit(self.gpa);
    self.client.deinit();
    self.* = undefined;
}

/// Interface to this provider. Valid while `self` does not move.
pub fn provider(self: *WebSocketProvider) Provider {
    return .{ .ptr = self, .vtable = &.{ .request = request } };
}

/// Connect, and keep the connection open in the background. Does nothing if the
/// provider is connected or reconnecting. Not safe to call from several tasks.
pub fn connect(self: *WebSocketProvider) ConnectError!void {
    const io = self.client.io;
    if (self.task) |*task| {
        if (self.running.load(.acquire)) return;
        task.await(io);
        self.task = null;
    }
    self.stopping.store(false, .release);
    try self.open();
    self.running.store(true, .release);
    self.task = io.concurrent(run, .{self}) catch |err| {
        self.running.store(false, .release);
        self.close();
        return err;
    };
}

/// Close the connection and stop reconnecting. Not safe to call from several tasks.
pub fn disconnect(self: *WebSocketProvider) void {
    const io = self.client.io;
    if (self.task == null) return;
    self.stopping.store(true, .release);
    // The close frame is a courtesy. Do not wait long for a peer that stopped reading.
    self.send(.connection_close, "\x03\xe8", .fromSeconds(1)) catch |err| {
        if (err == error.Canceled) io.recancel();
    };
    self.task.?.cancel(io);
    self.task = null;
}

/// Subscribe with `eth_subscribe`. `params` is an array such as `.{"newHeads"}`.
/// The caller must call `deinit` on the subscription.
pub fn subscribe(self: *WebSocketProvider, params: anytype) SubscribeError!*Subscription {
    const json = try std.json.Stringify.valueAlloc(self.gpa, params, .{});
    defer self.gpa.free(json);
    const subscription = try self.gpa.create(Subscription);
    subscription.* = .{ .owner = self };
    errdefer subscription.deinit();
    const response = try self.roundTrip("eth_subscribe", json, subscription);
    defer response.deinit();
    if (try response.unwrap() != .string) return error.InvalidResponse;
    return subscription;
}

pub const Notification = struct {
    arena: *std.heap.ArenaAllocator,
    /// `params.result` of the notification.
    result: std.json.Value,

    pub fn deinit(self: Notification) void {
        Response.destroyArena(self.arena);
    }
};

pub const Subscription = struct {
    owner: *WebSocketProvider,
    /// Null until the node accepts the subscription. Owned.
    id: ?[]const u8 = null,
    queue: std.Deque(Notification) = .empty,
    changed: Io.Condition = .init,
    closed: bool = false,
    /// Notifications discarded because the queue was full.
    dropped: u64 = 0,

    /// Wait for the next notification. Returns null once the connection closed
    /// and the queue is empty. The caller must call `deinit` on the notification.
    pub fn next(self: *Subscription) Io.Cancelable!?Notification {
        const io = self.owner.client.io;
        try self.owner.mutex.lock(io);
        defer self.owner.mutex.unlock(io);
        while (true) {
            if (self.queue.popFront()) |notification| return notification;
            if (self.closed) return null;
            try self.changed.wait(io, &self.owner.mutex);
        }
    }

    /// Unsubscribe and free. No task may be waiting in `next`.
    pub fn deinit(self: *Subscription) void {
        const owner = self.owner;
        const io = owner.client.io;
        owner.mutex.lockUncancelable(io);
        const active = if (self.id) |id| owner.subscriptions.get(id) == self and owner.subscriptions.remove(id) else false;
        owner.mutex.unlock(io);
        if (active) owner.unsubscribe(self.id.?);

        while (self.queue.popFront()) |notification| notification.deinit();
        self.queue.deinit(owner.gpa);
        if (self.id) |id| owner.gpa.free(id);
        owner.gpa.destroy(self);
    }

    fn push(self: *Subscription, notification: Notification) Allocator.Error!void {
        const owner = self.owner;
        if (self.queue.len >= owner.options.max_queued_notifications) {
            const oldest = self.queue.popFront() orelse {
                notification.deinit();
                self.dropped += 1;
                return;
            };
            oldest.deinit();
            self.dropped += 1;
        }
        try self.queue.pushBack(owner.gpa, notification);
        self.changed.signal(owner.client.io);
    }
};

/// Tell the node to stop sending. Nothing waits for the answer.
fn unsubscribe(self: *WebSocketProvider, id: []const u8) void {
    const params = std.json.Stringify.valueAlloc(self.gpa, .{id}, .{}) catch return;
    defer self.gpa.free(params);
    const message = Provider.encodeRequest(self.gpa, self.nextId(), "eth_unsubscribe", params) catch return;
    defer self.gpa.free(message);
    self.send(.text, message, self.options.timeout) catch |err| {
        if (err == error.Canceled) self.client.io.recancel();
    };
}

fn nextId(self: *WebSocketProvider) u64 {
    return self.last_id.fetchAdd(1, .monotonic) + 1;
}

fn request(ptr: *anyopaque, gpa: Allocator, method: []const u8, params: []const u8) Provider.RequestError!Response {
    const self: *WebSocketProvider = @ptrCast(@alignCast(ptr));
    _ = gpa; // The background task allocates the response with `self.gpa`.
    return self.roundTrip(method, params, null);
}

fn roundTrip(
    self: *WebSocketProvider,
    method: []const u8,
    params: []const u8,
    subscription: ?*Subscription,
) Provider.RequestError!Response {
    const io = self.client.io;
    const id = self.nextId();
    const message = try Provider.encodeRequest(self.gpa, id, method, params);
    defer self.gpa.free(message);

    const limit = self.options.timeout;
    const deadline = (Io.Timeout{ .duration = .{ .raw = limit, .clock = .awake } }).toDeadline(io);
    var pending: Pending = .{ .subscription = subscription };
    {
        try self.mutex.lock(io);
        defer self.mutex.unlock(io);
        try self.pending.put(self.gpa, id, &pending);
    }
    self.send(.text, message, limit) catch |err| {
        if (self.withdraw(id, &pending)) |response| response.deinit();
        return switch (err) {
            error.Canceled, error.ConcurrencyUnavailable => |e| e,
            error.Timeout => self.timeoutError(),
            error.Disconnected => .initError(self.gpa, RpcError.Code.disconnected, "WebSocket not connected", .{}),
        };
    };
    pending.done.waitTimeout(io, deadline) catch |err| {
        const late = self.withdraw(id, &pending);
        switch (err) {
            error.Canceled => |e| {
                if (late) |response| response.deinit();
                return e;
            },
            error.Timeout => return late orelse self.timeoutError(),
        }
    };
    return pending.response orelse
        .initError(self.gpa, RpcError.Code.disconnected, "WebSocket connection closed", .{});
}

fn timeoutError(self: *WebSocketProvider) Allocator.Error!Response {
    return .initError(self.gpa, RpcError.Code.resource_unavailable, "Request timeout after {d}ms", .{
        self.options.timeout.toMilliseconds(),
    });
}

/// Stop waiting for request `id`. Returns the response if it already arrived.
fn withdraw(self: *WebSocketProvider, id: u64, pending: *Pending) ?Response {
    const io = self.client.io;
    self.mutex.lockUncancelable(io);
    defer self.mutex.unlock(io);
    _ = self.pending.remove(id);
    return pending.response;
}

const SendError = Io.Cancelable || error{Disconnected};

/// Without a limit, a peer that stops reading would block every writer.
fn send(
    self: *WebSocketProvider,
    opcode: frame.Opcode,
    payload: []const u8,
    limit: Io.Duration,
) timeout.Error(SendError!void)!void {
    return timeout.call(self.client.io, limit, sendUnlimited, .{ self, opcode, payload });
}

fn sendUnlimited(self: *WebSocketProvider, opcode: frame.Opcode, payload: []const u8) SendError!void {
    const io = self.client.io;
    try self.write_mutex.lock(io);
    defer self.write_mutex.unlock(io);
    if (self.write_failed) return error.Disconnected;
    const connection = (self.connection orelse return error.Disconnected).connection.?;
    var mask: [4]u8 = undefined;
    io.random(&mask);
    sendFrame(connection, opcode, payload, mask) catch {
        // Part of the frame may be on the wire, so the connection is unusable.
        // Reject later writes even if shutdown fails to wake the reader.
        self.write_failed = true;
        const protection = io.swapCancelProtection(.blocked);
        defer _ = io.swapCancelProtection(protection);
        connection.stream_reader.stream.shutdown(io, .both) catch {};
        return error.Disconnected;
    };
}

fn sendFrame(
    connection: *std.http.Client.Connection,
    opcode: frame.Opcode,
    payload: []const u8,
    mask: [4]u8,
) Io.Writer.Error!void {
    try frame.write(connection.writer(), opcode, payload, mask);
    try connection.flush();
}

/// Background task: read until the connection fails, then reconnect.
fn run(self: *WebSocketProvider) void {
    defer self.running.store(false, .release);
    while (true) {
        // Any failure means the same thing: this connection is over.
        self.readMessages() catch {};
        self.close();
        if (!self.options.reconnect or !self.reopen()) return;
    }
}

fn reopen(self: *WebSocketProvider) bool {
    const max_attempts = self.options.max_reconnect_attempts;
    var attempts: u32 = 0;
    while (max_attempts == 0 or attempts < max_attempts) : (attempts +|= 1) {
        // `disconnect` sets the flag first, because reads and connection attempts
        // can absorb the cancelation.
        if (self.stopping.load(.acquire)) return false;
        self.client.io.sleep(self.options.reconnect_delay, .awake) catch return false;
        self.open() catch continue;
        return true;
    }
    return false;
}

fn open(self: *WebSocketProvider) ConnectError!void {
    const connection = try timeout.call(self.client.io, self.options.timeout, handshake, .{self});
    self.write_mutex.lockUncancelable(self.client.io);
    defer self.write_mutex.unlock(self.client.io);
    self.connection = connection;
    self.write_failed = false;
}

fn handshake(self: *WebSocketProvider) ConnectError!*std.http.Client.Request {
    const io = self.client.io;
    var nonce: [16]u8 = undefined;
    io.random(&nonce);
    var key: [std.base64.standard.Encoder.calcSize(nonce.len)]u8 = undefined;
    _ = std.base64.standard.Encoder.encode(&key, &nonce);

    const upgrade = [_]std.http.Header{
        .{ .name = "Upgrade", .value = "websocket" },
        .{ .name = "Sec-WebSocket-Key", .value = &key },
        .{ .name = "Sec-WebSocket-Version", .value = "13" },
    };
    // `std.http.Client` accepts `privileged_headers` but does not send them.
    const headers = try std.mem.concat(self.gpa, std.http.Header, &.{ &upgrade, self.options.headers });
    defer self.gpa.free(headers);
    const connection = try self.gpa.create(std.http.Client.Request);
    errdefer self.gpa.destroy(connection);
    connection.* = try self.client.request(.GET, self.uri, .{
        .redirect_behavior = .unhandled,
        .headers = .{ .connection = .{ .override = "Upgrade" }, .accept_encoding = .omit },
        .extra_headers = headers,
    });
    errdefer {
        // Without this, deinit waits for the rest of the response.
        connection.connection.?.closing = true;
        connection.deinit();
    }
    try connection.sendBodiless();
    connection.extra_headers = &.{}; // Freed when this function returns.
    const response = try connection.receiveHead(&.{});
    if (response.head.status != .switching_protocols or !isAccepted(response.head, &key)) return error.HandshakeRejected;
    return connection;
}

/// Whether the server agreed to upgrade and proved that it understood the key
/// (RFC 6455 section 4.1).
fn isAccepted(head: std.http.Client.Response.Head, key: []const u8) bool {
    var digest: [std.crypto.hash.Sha1.digest_length]u8 = undefined;
    var sha1: std.crypto.hash.Sha1 = .init(.{});
    sha1.update(key);
    sha1.update("258EAFA5-E914-47DA-95CA-C5AB0DC85B11");
    sha1.final(&digest);
    var expected: [std.base64.standard.Encoder.calcSize(digest.len)]u8 = undefined;
    _ = std.base64.standard.Encoder.encode(&expected, &digest);

    var upgrades = false;
    var connection_upgrades = false;
    var accepts_key = false;
    var headers = head.iterateHeaders();
    while (headers.next()) |header| {
        if (std.ascii.eqlIgnoreCase(header.name, "upgrade")) {
            upgrades = hasToken(header.value, "websocket");
        } else if (std.ascii.eqlIgnoreCase(header.name, "connection")) {
            connection_upgrades = hasToken(header.value, "upgrade");
        } else if (std.ascii.eqlIgnoreCase(header.name, "sec-websocket-extensions") or
            std.ascii.eqlIgnoreCase(header.name, "sec-websocket-protocol"))
        {
            return false; // The client asked for neither.
        } else if (std.ascii.eqlIgnoreCase(header.name, "sec-websocket-accept")) {
            accepts_key = std.mem.eql(u8, std.mem.trim(u8, header.value, " \t"), &expected);
        }
    }
    return upgrades and connection_upgrades and accepts_key;
}

fn hasToken(list: []const u8, expected: []const u8) bool {
    var tokens = std.mem.tokenizeAny(u8, list, ", \t");
    while (tokens.next()) |token| if (std.ascii.eqlIgnoreCase(token, expected)) return true;
    return false;
}

/// Close the connection, fail the requests in flight and end subscriptions.
fn close(self: *WebSocketProvider) void {
    const io = self.client.io;
    const protection = io.swapCancelProtection(.blocked);
    defer _ = io.swapCancelProtection(protection);

    const connection = self.connection.?;
    // Release a writer that is blocked on this connection before waiting for its lock.
    connection.connection.?.stream_reader.stream.shutdown(io, .both) catch {};
    self.write_mutex.lockUncancelable(io);
    self.connection = null;
    self.write_mutex.unlock(io);
    connection.connection.?.closing = true;
    connection.deinit();
    self.gpa.destroy(connection);

    self.mutex.lockUncancelable(io);
    defer self.mutex.unlock(io);
    var requests = self.pending.valueIterator();
    while (requests.next()) |pending| pending.*.done.set(io);
    self.pending.clearRetainingCapacity();
    var subscriptions = self.subscriptions.valueIterator();
    while (subscriptions.next()) |subscription| {
        subscription.*.closed = true;
        subscription.*.changed.broadcast(io);
    }
    self.subscriptions.clearRetainingCapacity();
}

fn readMessages(self: *WebSocketProvider) !void {
    const reader = self.connection.?.connection.?.reader();
    var messages: frame.MessageReader = .{ .max_message_size = self.options.max_message_size };
    defer messages.deinit(self.gpa);
    while (true) {
        const message = try messages.next(self.gpa, reader);
        switch (message.opcode) {
            .text, .binary => try self.dispatch(message.payload),
            .ping => try self.send(.pong, message.payload, self.options.timeout),
            .connection_close => return self.send(.connection_close, message.payload, .fromSeconds(1)),
            else => {},
        }
    }
}

/// Route a message to the request or subscription it belongs to. Ignores
/// messages that belong to neither.
fn dispatch(self: *WebSocketProvider, payload: []const u8) (Allocator.Error || Io.Cancelable)!void {
    const io = self.client.io;
    const arena = try Response.createArena(self.gpa);
    var arena_used = false;
    defer if (!arena_used) Response.destroyArena(arena);
    const message = Response.parseJson(arena, payload) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return,
    };
    if (message != .object) return;

    try self.mutex.lock(io);
    defer self.mutex.unlock(io);
    if (message.object.get("method") != null) {
        const params = message.object.get("params") orelse return;
        if (params != .object) return;
        const id = params.object.get("subscription") orelse return;
        const result = params.object.get("result") orelse return;
        if (id != .string) return;
        const subscription = self.subscriptions.get(id.string) orelse return;
        try subscription.push(.{ .arena = arena, .result = result });
        arena_used = true;
        return;
    }
    const id_value = message.object.get("id") orelse return;
    if (id_value != .integer) return;
    const id = std.math.cast(u64, id_value.integer) orelse return;
    const pending = self.pending.get(id) orelse return;
    const response: Response = .{ .arena = arena, .outcome = Response.outcomeOf(message, id) };
    // Register before the next message is read: it can be the first notification.
    if (pending.subscription) |subscription| try self.register(subscription, response);
    _ = self.pending.remove(id);
    pending.response = response;
    arena_used = true;
    pending.done.set(io);
}

fn register(self: *WebSocketProvider, subscription: *Subscription, response: Response) Allocator.Error!void {
    const result = response.unwrap() catch return;
    if (result != .string) return;
    const id = try self.gpa.dupe(u8, result.string);
    errdefer self.gpa.free(id);
    const entry = try self.subscriptions.getOrPut(self.gpa, id);
    if (entry.found_existing) {
        // The node reused an ID. Notifications can only go to one subscription.
        entry.value_ptr.*.closed = true;
        entry.value_ptr.*.changed.broadcast(self.client.io);
    }
    entry.key_ptr.* = id;
    entry.value_ptr.* = subscription;
    subscription.id = id;
}

/// Loopback node whose answer depends on the method name.
const TestNode = struct {
    listener: Io.net.Server,
    url_buffer: [64]u8 = undefined,
    /// Handshakes to reject before accepting one.
    rejections: u32 = 0,
    /// Send this instead of the right `Sec-WebSocket-Accept` key.
    wrong_key: bool = false,
    /// Select a subprotocol that the client did not offer.
    selects_protocol: bool = false,
    connections: std.atomic.Value(u32) = .init(0),
    unsubscribed: Io.Event = .unset,
    /// `test_stall` stops the node from reading until this is set.
    resume_reading: Io.Event = .unset,
    stopping: std.atomic.Value(bool) = .init(false),
    authorized: bool = false,
    ponged: bool = false,

    fn init(io: Io) !TestNode {
        const address: Io.net.IpAddress = .{ .ip4 = .loopback(0) };
        return .{ .listener = try address.listen(io, .{}) };
    }

    fn url(self: *TestNode) ![]const u8 {
        return std.fmt.bufPrint(&self.url_buffer, "ws://127.0.0.1:{d}/rpc", .{self.listener.socket.address.getPort()});
    }

    fn run(self: *TestNode, io: Io) void {
        while (!self.stopping.load(.acquire)) {
            const stream = self.listener.accept(io) catch return;
            defer stream.close(io);
            _ = self.connections.fetchAdd(1, .release);
            self.serve(io, stream) catch {};
        }
    }

    fn serve(self: *TestNode, io: Io, stream: Io.net.Stream) !void {
        var read_buffer: [4096]u8 = undefined;
        var write_buffer: [4096]u8 = undefined;
        var reader = stream.reader(io, &read_buffer);
        var writer = stream.writer(io, &write_buffer);
        var server: std.http.Server = .init(&reader.interface, &writer.interface);
        var incoming = try server.receiveHead();
        var headers = incoming.iterateHeaders();
        while (headers.next()) |header| {
            if (std.ascii.eqlIgnoreCase(header.name, "authorization")) self.authorized = true;
        }
        if (self.rejections > 0) {
            self.rejections -= 1;
            return incoming.respond("no", .{ .status = .forbidden });
        }
        const key = incoming.upgradeRequested().websocket.?;
        var socket = try incoming.respondWebSocket(.{
            .key = if (self.wrong_key) "wrong" else key,
            .extra_headers = if (self.selects_protocol) &.{.{ .name = "Sec-WebSocket-Protocol", .value = "x" }} else &.{},
        });
        try socket.flush();
        while (true) {
            const message = try socket.readSmallMessage();
            const gpa = std.testing.allocator;
            const call = try std.json.parseFromSlice(struct {
                id: u64,
                method: []const u8,
                params: std.json.Value,
            }, gpa, message.data, .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
            defer call.deinit();
            if (!try self.answer(&socket, call.value.id, call.value.method)) return;
        }
    }

    /// Returns false to close the connection.
    fn answer(self: *TestNode, socket: *std.http.Server.WebSocket, id: u64, method: []const u8) !bool {
        const is = struct {
            fn is(actual: []const u8, expected: []const u8) bool {
                return std.mem.eql(u8, actual, expected);
            }
        }.is;
        var buffer: [256]u8 = undefined;
        const reply = try std.fmt.bufPrint(&buffer, "{{\"jsonrpc\":\"2.0\",\"id\":{d},\"result\":\"0x{x}\"}}", .{ id, id });
        if (is(method, "test_silent")) return true;
        if (is(method, "test_drop")) return false;
        if (is(method, "test_stall")) {
            try self.resume_reading.wait(std.testing.io);
            return false;
        }
        if (is(method, "test_close")) {
            try socket.writeMessage("\x03\xe8", .connection_close);
            return true;
        }
        if (is(method, "test_ping")) {
            try socket.writeMessage("hi", .ping);
            const pong = try socket.input.takeArray(8);
            self.ponged = pong[0] == 0x8a and pong[1] == 0x82 and pong[6] ^ pong[2] == 'h' and pong[7] ^ pong[3] == 'i';
        }
        if (is(method, "test_noise")) {
            for ([_][]const u8{
                "not json",                                        "[]",
                "{}",                                              "{\"id\":999,\"result\":1}",
                "{\"id\":\"1\",\"result\":1}",                     "{\"id\":-1,\"result\":1}",
                "{\"method\":\"eth_subscription\"}",               "{\"method\":\"eth_subscription\",\"params\":[]}",
                "{\"method\":\"eth_subscription\",\"params\":{}}", "{\"method\":\"x\",\"params\":{\"subscription\":\"0x9\",\"result\":1}}",
            }) |noise| try socket.writeMessageUnflushed(noise, .text);
        }
        if (is(method, "test_fragments")) {
            try socket.output.writeAll(&.{ 0x01, 5 });
            try socket.output.writeAll(reply[0..5]);
            try socket.output.writeAll(&.{ 0x80, @intCast(reply.len - 5) });
            try socket.output.writeAll(reply[5..]);
            try socket.flush();
            return true;
        }
        if (is(method, "eth_unsubscribe")) self.unsubscribed.set(std.testing.io);
        try socket.writeMessageUnflushed(reply, .text);
        if (is(method, "eth_subscribe")) {
            // In the same packet as the answer, so the client must be registered already.
            for ([_][]const u8{ "1", "2", "3" }) |number| {
                var notification: [256]u8 = undefined;
                try socket.writeMessageUnflushed(try std.fmt.bufPrint(
                    &notification,
                    "{{\"method\":\"eth_subscription\",\"params\":{{\"subscription\":\"0x{x}\",\"result\":{s}}}}}",
                    .{ id, number },
                ), .text);
            }
        }
        try socket.flush();
        return true;
    }
};

const TestSession = struct {
    node: TestNode,
    server: Io.Future(void),
    client: WebSocketProvider,

    fn start(self: *TestSession, options: Options) !void {
        return self.startWithClientIo(options, std.testing.io);
    }

    fn startWithClientIo(self: *TestSession, options: Options, client_io: Io) !void {
        const io = std.testing.io;
        self.node = try .init(io);
        errdefer self.node.listener.deinit(io);
        var with_url = options;
        with_url.url = try self.node.url();
        self.client = try .init(std.testing.allocator, client_io, with_url);
        self.server = try io.concurrent(TestNode.run, .{ &self.node, io });
    }

    fn stop(self: *TestSession) void {
        const io = std.testing.io;
        self.client.deinit();
        // An open connection can absorb the cancelation, so set a flag too.
        self.node.stopping.store(true, .release);
        self.server.cancel(io);
        self.node.listener.deinit(io);
    }

    fn expectStopped(self: *TestSession) !void {
        const io = std.testing.io;
        const started_at = Io.Timestamp.now(io, .awake);
        while (self.client.running.load(.acquire)) {
            if (started_at.durationTo(.now(io, .awake)).toMilliseconds() >= 5000)
                return error.ProviderDidNotStop;
            try io.sleep(.fromMilliseconds(1), .awake);
        }
    }

    fn expectError(self: *TestSession, code: i64, method: []const u8) !void {
        const response = try self.client.provider().request(std.testing.allocator, method, .{});
        defer response.deinit();
        try std.testing.expectEqual(code, response.outcome.err.code);
    }

    fn expectAnswer(self: *TestSession, method: []const u8) !void {
        const response = try self.client.provider().request(std.testing.allocator, method, .{});
        defer response.deinit();
        try std.testing.expect(std.mem.startsWith(u8, (try response.unwrap()).string, "0x"));
    }
};

const test_reconnect: Options = .{ .url = "", .reconnect_delay = .zero };

test "answers requests, including through pings, fragments and unrelated messages" {
    var session: TestSession = undefined;
    try session.start(.{ .url = "", .headers = &.{.{ .name = "Authorization", .value = "Bearer token" }} });
    defer session.stop();
    try session.expectError(4900, "eth_test"); // before connect
    try session.client.connect();
    try session.client.connect(); // no second connection
    for ([_][]const u8{ "eth_test", "test_ping", "test_fragments", "test_noise" }) |method| {
        try session.expectAnswer(method);
    }
    try std.testing.expect(session.node.authorized and session.node.ponged);
    try std.testing.expectEqual(@as(u32, 1), session.node.connections.load(.acquire));

    session.client.disconnect();
    try session.expectError(4900, "eth_test");
}

test "matches answers to concurrent requests" {
    var session: TestSession = undefined;
    try session.start(test_reconnect);
    defer session.stop();
    try session.client.connect();
    const io = std.testing.io;
    var tasks: [16]Io.Future(anyerror!u64) = undefined;
    for (&tasks) |*task| task.* = io.async(requestId, .{&session.client});
    var seen: std.StaticBitSet(tasks.len + 1) = .empty;
    for (&tasks) |*task| seen.set(@intCast(try task.await(io)));
    try std.testing.expectEqual(tasks.len, seen.count());
}

fn requestId(client: *WebSocketProvider) anyerror!u64 {
    return client.provider().getBlockNumber(std.testing.allocator);
}

test "a request that gets no answer times out" {
    var session: TestSession = undefined;
    try session.start(.{ .url = "", .timeout = .fromMilliseconds(50) });
    defer session.stop();
    try session.client.connect();
    try session.expectError(-32002, "test_silent");
    try std.testing.expectEqual(@as(usize, 0), session.client.pending.count());
}

test "a node that stops reading fails requests instead of blocking them" {
    try expectStalledWrite(std.testing.io);
}

test "a failed write disables the connection even if socket shutdown fails" {
    var io = std.testing.io;
    var vtable = io.vtable.*;
    vtable.netShutdown = Io.failingNetShutdown;
    io.vtable = &vtable;
    try expectStalledWrite(io);
}

fn expectStalledWrite(io: Io) !void {
    const gpa = std.testing.allocator;
    var session: TestSession = undefined;
    try session.startWithClientIo(.{
        .url = "",
        .timeout = .fromMilliseconds(100),
        .reconnect = false,
    }, io);
    defer session.stop();
    errdefer session.node.resume_reading.set(std.testing.io);
    try session.client.connect();
    try session.expectError(-32002, "test_stall");

    // More than the socket buffers hold.
    const large = try gpa.alloc(u8, 32 * 1024 * 1024);
    defer gpa.free(large);
    @memset(large, 'a');
    const response = try session.client.provider().request(gpa, "eth_test", .{large});
    defer response.deinit();
    try std.testing.expectEqual(@as(i64, -32002), response.outcome.err.code);

    // No second timeout, even while the peer is stalled and the reader may still be running.
    try session.expectError(4900, "eth_test");
    session.node.resume_reading.set(std.testing.io);
    try session.expectStopped();
    try session.client.connect();
    try session.expectAnswer("eth_test");
}

test "canceling the caller withdraws the request" {
    var session: TestSession = undefined;
    try session.start(test_reconnect);
    defer session.stop();
    try session.client.connect();
    const io = std.testing.io;
    var caller = try io.concurrent(TestSession.expectAnswer, .{ &session, @as([]const u8, "test_silent") });
    try io.sleep(.fromMilliseconds(20), .awake);
    try std.testing.expectError(error.Canceled, caller.cancel(io));
    try std.testing.expectEqual(@as(usize, 0), session.client.pending.count());
    try session.expectAnswer("eth_test");
}

test "delivers notifications in order, then unsubscribes" {
    var session: TestSession = undefined;
    try session.start(test_reconnect);
    defer session.stop();
    try session.client.connect();
    const subscription = try session.client.subscribe(.{"newHeads"});
    for (1..4) |expected| {
        const notification = (try subscription.next()).?;
        defer notification.deinit();
        try std.testing.expectEqual(@as(i64, @intCast(expected)), notification.result.integer);
    }
    subscription.deinit();
    try session.node.unsubscribed.waitTimeout(std.testing.io, .{ .duration = .{ .raw = .fromSeconds(10), .clock = .awake } });
}

test "a full queue drops the oldest notifications" {
    var session: TestSession = undefined;
    try session.start(.{ .url = "", .max_queued_notifications = 2 });
    defer session.stop();
    try session.client.connect();
    const subscription = try session.client.subscribe(.{"newHeads"});
    defer subscription.deinit();
    try session.expectAnswer("eth_test"); // arrives after the notifications
    try std.testing.expectEqual(@as(u64, 1), subscription.dropped);
    const notification = (try subscription.next()).?;
    defer notification.deinit();
    try std.testing.expectEqual(@as(i64, 2), notification.result.integer);
}

test "a lost connection fails requests, ends subscriptions and reconnects" {
    for ([_][]const u8{ "test_drop", "test_close" }) |method| {
        var session: TestSession = undefined;
        try session.start(test_reconnect);
        defer session.stop();
        try session.client.connect();
        const subscription = try session.client.subscribe(.{"newHeads"});
        defer subscription.deinit();
        try session.expectError(4900, method);

        // Queued notifications are still delivered.
        for (0..3) |_| (try subscription.next()).?.deinit();
        try std.testing.expectEqual(null, try subscription.next());

        try expectReconnected(&session);
        try std.testing.expectEqual(@as(u32, 2), session.node.connections.load(.acquire));
        const again = try session.client.subscribe(.{"newHeads"});
        defer again.deinit();
        (try again.next()).?.deinit();
    }
}

fn expectReconnected(session: *TestSession) !void {
    for (0..1000) |_| {
        const response = try session.client.provider().request(std.testing.allocator, "eth_test", .{});
        defer response.deinit();
        if (response.outcome == .result) return;
        try std.testing.io.sleep(.fromMilliseconds(5), .awake);
    }
    return error.DidNotReconnect;
}

test "keeps trying to reconnect after a rejected handshake" {
    var session: TestSession = undefined;
    try session.start(test_reconnect);
    defer session.stop();
    try session.client.connect();
    session.node.rejections = 2;
    try session.expectError(4900, "test_drop");
    try expectReconnected(&session);
    try std.testing.expectEqual(@as(u32, 4), session.node.connections.load(.acquire));
}

test "stops reconnecting when told to, and connect starts again" {
    const cases = [_]struct { Options, u32 }{
        .{ .{ .url = "", .reconnect = false }, 1 },
        .{ .{ .url = "", .reconnect_delay = .zero, .max_reconnect_attempts = 2 }, 3 },
    };
    for (cases) |case| {
        var session: TestSession = undefined;
        try session.start(case[0]);
        defer session.stop();
        try session.client.connect();
        session.node.rejections = case[1] - 1;
        try session.expectError(4900, "test_drop");
        try session.expectStopped();
        try std.testing.expectEqual(case[1], session.node.connections.load(.acquire));
        try session.client.connect();
        try session.expectAnswer("eth_test");
    }
}

test "connect rejects servers that do not speak WebSocket" {
    var session: TestSession = undefined;
    try session.start(.{ .url = "" });
    defer session.stop();
    session.node.rejections = 1;
    try std.testing.expectError(error.HandshakeRejected, session.client.connect());
    session.node.wrong_key = true;
    try std.testing.expectError(error.HandshakeRejected, session.client.connect());
    session.node.wrong_key = false;
    session.node.selects_protocol = true;
    try std.testing.expectError(error.HandshakeRejected, session.client.connect());
}

test "a message over the size limit closes the connection" {
    var session: TestSession = undefined;
    try session.start(.{ .url = "", .max_message_size = 8, .reconnect = false });
    defer session.stop();
    try session.client.connect();
    try session.expectError(4900, "eth_test");
}

test "disconnect ends a request and a subscription that are waiting" {
    var session: TestSession = undefined;
    try session.start(test_reconnect);
    defer session.stop();
    try session.client.connect();
    const io = std.testing.io;
    const subscription = try session.client.subscribe(.{"newHeads"});
    defer subscription.deinit();
    for (0..3) |_| (try subscription.next()).?.deinit();
    var waiting = try io.concurrent(Subscription.next, .{subscription});
    var requesting = try io.concurrent(TestSession.expectError, .{ &session, @as(i64, 4900), @as([]const u8, "test_silent") });
    try io.sleep(.fromMilliseconds(20), .awake);
    session.client.disconnect();
    try std.testing.expectEqual(null, try waiting.await(io));
    try requesting.await(io);
}

test "init rejects endpoints that are not WebSocket" {
    const io = std.testing.io;
    try std.testing.expectError(error.UnsupportedUriScheme, init(std.testing.allocator, io, .{ .url = "http://127.0.0.1" }));
}
