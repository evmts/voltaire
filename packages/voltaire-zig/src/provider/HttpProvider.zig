//! JSON-RPC over HTTP.
//!
//! Reuses connections. Retries read requests that time out, fail to reach the
//! node, or get HTTP 408, 429, 502, 503 or 504. Retries any other request, such
//! as `eth_sendRawTransaction`, only after HTTP 429, because the node may have
//! acted on it. Does not follow redirects.

const std = @import("std");
const Provider = @import("Provider.zig");
const Response = @import("Response.zig");
const RpcError = @import("RpcError.zig");
const timeout = @import("timeout.zig");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const HttpProvider = @This();

client: std.http.Client,
uri: std.Uri,
options: Options,
last_id: std.atomic.Value(u64) = .init(0),

pub const Options = struct {
    /// `http` or `https` endpoint. Must outlive the provider.
    url: []const u8,
    /// Extra headers, such as `Authorization`. Must outlive the provider.
    headers: []const std.http.Header = &.{},
    /// Time limit for each attempt.
    timeout: Io.Duration = .fromSeconds(30),
    /// Attempts after the first one.
    retries: u32 = 3,
    retry_delay: Io.Duration = .fromSeconds(1),
    /// Longest response to accept after decompression, in bytes.
    max_response_size: usize = 128 * 1024 * 1024,
};

pub const InitError = std.Uri.ParseError || error{UnsupportedUriScheme};

/// `gpa` must be thread-safe if several tasks share the provider.
pub fn init(gpa: Allocator, io: Io, options: Options) InitError!HttpProvider {
    const uri = try std.Uri.parse(options.url);
    const supported = std.ascii.eqlIgnoreCase(uri.scheme, "http") or std.ascii.eqlIgnoreCase(uri.scheme, "https");
    if (!supported) return error.UnsupportedUriScheme;
    return .{ .client = .{ .allocator = gpa, .io = io }, .uri = uri, .options = options };
}

/// Close all connections. No request may be running.
pub fn deinit(self: *HttpProvider) void {
    self.client.deinit();
    self.* = undefined;
}

/// Interface to this provider. Valid while `self` does not move.
pub fn provider(self: *HttpProvider) Provider {
    return .{ .ptr = self, .vtable = &.{ .request = request } };
}

fn request(ptr: *anyopaque, gpa: Allocator, method: []const u8, params: []const u8) Provider.RequestError!Response {
    const self: *HttpProvider = @ptrCast(@alignCast(ptr));
    const id = self.last_id.fetchAdd(1, .monotonic) + 1;
    const body = try Provider.encodeRequest(gpa, id, method, params);
    defer gpa.free(body);

    const repeatable = isRepeatable(method);
    var retries_left = self.options.retries;
    while (true) : (retries_left -= 1) {
        const attempt = try self.attemptWithTimeout(gpa, body, id);
        const may_retry = switch (attempt.retry) {
            .never => false,
            .if_repeatable => repeatable,
            .always => true,
        };
        if (!may_retry or retries_left == 0) return attempt.response;
        attempt.response.deinit();
        try self.client.io.sleep(self.options.retry_delay, .awake);
    }
}

const Attempt = struct {
    response: Response,
    retry: Retry,
};

const Retry = enum {
    never,
    /// The node may have acted on the request.
    if_repeatable,
    /// The node refused the request.
    always,
};

/// Whether sending the request twice has the same effect as sending it once.
fn isRepeatable(method: []const u8) bool {
    // Returns what changed since the previous call.
    if (std.mem.eql(u8, method, "eth_getFilterChanges")) return false;
    const prefixes = [_][]const u8{
        "eth_get",      "eth_call",         "eth_estimate",             "eth_blockNumber",
        "eth_chainId",  "eth_gasPrice",     "eth_maxPriorityFeePerGas", "eth_feeHistory",
        "eth_blobBase", "eth_createAccess", "eth_simulate",             "eth_syncing",
        "eth_accounts", "net_",             "web3_",                    "txpool_",
        "debug_trace",  "debug_get",        "trace_",
    };
    for (prefixes) |prefix| if (std.mem.startsWith(u8, method, prefix)) return true;
    return false;
}

fn attemptWithTimeout(self: *HttpProvider, gpa: Allocator, body: []const u8, id: u64) Provider.RequestError!Attempt {
    return timeout.call(self.client.io, self.options.timeout, attemptOnce, .{ self, gpa, body, id }) catch |err| switch (err) {
        error.OutOfMemory, error.Canceled, error.ConcurrencyUnavailable => |e| e,
        error.StreamTooLong => .{
            .retry = .never,
            .response = try .initError(gpa, RpcError.Code.internal_error, "Response larger than {d} bytes", .{
                self.options.max_response_size,
            }),
        },
        error.Timeout => .{
            .retry = .if_repeatable,
            .response = try .initError(gpa, RpcError.Code.resource_unavailable, "Request timeout after {d}ms", .{
                self.options.timeout.toMilliseconds(),
            }),
        },
        else => .{
            .retry = .if_repeatable,
            .response = try .initError(gpa, RpcError.Code.disconnected, "Request failed: {t}", .{err}),
        },
    };
}

fn attemptOnce(self: *HttpProvider, gpa: Allocator, body: []const u8, id: u64) std.http.Client.FetchError!Attempt {
    var sent = try self.client.request(.POST, self.uri, .{
        .redirect_behavior = .unhandled,
        .headers = .{ .content_type = .{ .override = "application/json" } },
        .extra_headers = self.options.headers,
    });
    defer sent.deinit();
    // Without this, `deinit` reads the rest of a response that is too large.
    errdefer if (sent.connection) |connection| {
        connection.closing = true;
    };
    sent.transfer_encoding = .{ .content_length = body.len };
    var writer = try sent.sendBodyUnflushed(&.{});
    try writer.writer.writeAll(body);
    try writer.end();
    try sent.connection.?.flush();

    var received = try sent.receiveHead(&.{});
    const status = received.head.status;
    const text = try readBody(gpa, &received, self.options.max_response_size);
    defer gpa.free(text);
    return readResponse(gpa, status, text, id);
}

/// `std.http.Client.fetch` has no size limit, and a small body can inflate to a huge one.
fn readBody(gpa: Allocator, received: *std.http.Client.Response, max_size: usize) std.http.Client.FetchError![]u8 {
    const window: []u8 = switch (received.head.content_encoding) {
        .identity => &.{},
        .gzip, .deflate => try gpa.alloc(u8, std.compress.flate.max_window_len),
        .zstd, .compress => return error.UnsupportedCompressionMethod,
    };
    defer gpa.free(window);
    var transfer_buffer: [64]u8 = undefined;
    var decompress: std.http.Decompress = undefined;
    const reader = received.readerDecompressing(&transfer_buffer, &decompress, window);
    return reader.allocRemaining(gpa, .limited(max_size)) catch |err| switch (err) {
        error.ReadFailed => received.bodyErr() orelse error.ReadFailed,
        else => |e| e,
    };
}

fn readResponse(gpa: Allocator, status: std.http.Status, body: []const u8, id: u64) Allocator.Error!Attempt {
    if (status.class() == .success) return .{ .response = try .parse(gpa, body, id), .retry = .never };

    const arena = try Response.createArena(gpa);
    errdefer Response.destroyArena(arena);
    // An error object from the node says more than the HTTP status.
    if (try parseOrNull(arena, body)) |message| {
        if (Response.nodeError(message)) |err| {
            return .{ .response = .{ .arena = arena, .outcome = .{ .err = err } }, .retry = .never };
        }
    }
    const data = try std.json.Stringify.valueAlloc(arena.allocator(), .{
        .status = @backingInt(status),
        .body = body,
    }, .{});
    const message = try std.fmt.allocPrint(arena.allocator(), "HTTP {d}: {s}", .{
        @backingInt(status), status.phrase() orelse "Unknown status",
    });
    return .{
        .retry = retryAfter(status),
        .response = .{ .arena = arena, .outcome = .{ .err = .{
            .code = httpErrorCode(status),
            .message = message,
            .data = try parseOrNull(arena, data),
        } } },
    };
}

fn parseOrNull(arena: *std.heap.ArenaAllocator, text: []const u8) Allocator.Error!?std.json.Value {
    return Response.parseJson(arena, text) catch |err| switch (err) {
        error.OutOfMemory => |e| e,
        else => null,
    };
}

fn retryAfter(status: std.http.Status) Retry {
    return switch (status) {
        .too_many_requests => .always,
        .request_timeout, .bad_gateway, .service_unavailable, .gateway_timeout => .if_repeatable,
        else => .never,
    };
}

fn httpErrorCode(status: std.http.Status) i64 {
    return switch (status) {
        .unauthorized, .forbidden => RpcError.Code.unauthorized,
        .too_many_requests => RpcError.Code.limit_exceeded,
        .request_timeout, .bad_gateway, .service_unavailable, .gateway_timeout => RpcError.Code.resource_unavailable,
        else => RpcError.Code.internal_error,
    };
}

/// Plays a script of replies on a loopback port.
const TestNode = struct {
    listener: Io.net.Server,
    replies: []const Reply,
    served: usize = 0,
    connections: usize = 0,
    last_body: [256]u8 = undefined,
    last_body_len: usize = 0,
    authorized: bool = false,
    url_buffer: [64]u8 = undefined,
    stopping: std.atomic.Value(bool) = .init(false),

    const Reply = union(enum) {
        answer: struct { std.http.Status, []const u8 },
        gzip: []const u8,
        /// Never answer. Wait for the client to close the connection.
        hang,
        /// Close the connection without an answer.
        drop,
    };

    fn init(io: Io, replies: []const Reply) !TestNode {
        const address: Io.net.IpAddress = .{ .ip4 = .loopback(0) };
        return .{ .listener = try address.listen(io, .{}), .replies = replies };
    }

    fn url(self: *TestNode) ![]const u8 {
        return std.fmt.bufPrint(&self.url_buffer, "http://127.0.0.1:{d}/rpc", .{self.listener.socket.address.getPort()});
    }

    fn run(self: *TestNode, io: Io) void {
        while (self.served < self.replies.len and !self.stopping.load(.acquire)) {
            const stream = self.listener.accept(io) catch return;
            defer stream.close(io);
            self.connections += 1;
            self.serveConnection(io, stream) catch {};
        }
    }

    /// A connection that is kept alive can absorb the cancelation, so set a flag too.
    fn stop(self: *TestNode, io: Io, server: *Io.Future(void)) void {
        self.stopping.store(true, .release);
        server.cancel(io);
    }

    fn serveConnection(self: *TestNode, io: Io, stream: Io.net.Stream) !void {
        var read_buffer: [4096]u8 = undefined;
        var write_buffer: [4096]u8 = undefined;
        var reader = stream.reader(io, &read_buffer);
        var writer = stream.writer(io, &write_buffer);
        var server: std.http.Server = .init(&reader.interface, &writer.interface);
        while (self.served < self.replies.len) {
            var incoming = try server.receiveHead();
            var headers = incoming.iterateHeaders();
            while (headers.next()) |header| {
                if (std.ascii.eqlIgnoreCase(header.name, "authorization")) self.authorized = true;
            }
            var body_buffer: [256]u8 = undefined;
            self.last_body_len = try incoming.readerExpectNone(&body_buffer).readSliceShort(&self.last_body);
            const reply = self.replies[self.served];
            self.served += 1;
            switch (reply) {
                .answer => |answer| try incoming.respond(answer[1], .{ .status = answer[0] }),
                .gzip => |body| try incoming.respond(body, .{
                    .extra_headers = &.{.{ .name = "content-encoding", .value = "gzip" }},
                }),
                .hang => _ = try reader.interface.discardRemaining(),
                .drop => return,
            }
        }
    }
};

fn testRequest(node: *TestNode, options: Options) !Response {
    return testMethod(node, "eth_call", options);
}

/// Run `replies` against one request and return the response.
fn testMethod(node: *TestNode, method: []const u8, options: Options) !Response {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var http: HttpProvider = try .init(gpa, io, options);
    defer http.deinit();
    var server = try io.concurrent(TestNode.run, .{ node, io });
    defer node.stop(io, &server);
    return http.provider().request(gpa, method, .{ "a", 1 });
}

const test_success: TestNode.Reply = .{ .answer = .{ .ok, "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":\"0x1\"}" } };

test "sends a JSON-RPC request with the configured headers" {
    var node: TestNode = try .init(std.testing.io, &.{test_success});
    defer node.listener.deinit(std.testing.io);
    const response = try testRequest(&node, .{
        .url = try node.url(),
        .headers = &.{.{ .name = "Authorization", .value = "Bearer token" }},
    });
    defer response.deinit();
    try std.testing.expectEqualStrings("0x1", (try response.unwrap()).string);
    try std.testing.expectEqualStrings(
        "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"eth_call\",\"params\":[\"a\",1]}",
        node.last_body[0..node.last_body_len],
    );
    try std.testing.expect(node.authorized);
}

test "reuses one connection and gives each request its own ID" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var node: TestNode = try .init(io, &.{
        .{ .answer = .{ .ok, "{\"id\":1,\"result\":\"0x1\"}" } },
        .{ .answer = .{ .ok, "{\"id\":2,\"result\":\"0x2\"}" } },
        .{ .answer = .{ .ok, "{\"id\":3,\"result\":\"0x3\"}" } },
    });
    defer node.listener.deinit(io);
    var http: HttpProvider = try .init(gpa, io, .{ .url = try node.url() });
    defer http.deinit();
    var server = try io.concurrent(TestNode.run, .{ &node, io });
    defer node.stop(io, &server);
    for (1..4) |expected| {
        try std.testing.expectEqual(@as(u64, expected), try http.provider().getBlockNumber(gpa));
    }
    server.await(io);
    try std.testing.expectEqual(@as(usize, 1), node.connections);
}

test "retries busy statuses, dropped connections and timeouts" {
    const busy: TestNode.Reply = .{ .answer = .{ .service_unavailable, "busy" } };
    const scripts = [_][]const TestNode.Reply{
        &.{ busy, test_success },
        &.{ .{ .answer = .{ .too_many_requests, "" } }, busy, test_success },
        &.{ .drop, test_success },
        &.{ .hang, test_success },
    };
    for (scripts) |script| {
        var node: TestNode = try .init(std.testing.io, script);
        defer node.listener.deinit(std.testing.io);
        const response = try testRequest(&node, .{
            .url = try node.url(),
            .timeout = .fromMilliseconds(500),
            .retry_delay = .zero,
        });
        defer response.deinit();
        try std.testing.expectEqualStrings("0x1", (try response.unwrap()).string);
        try std.testing.expectEqual(script.len, node.served);
    }
}

test "sends a request that changes state again only if the node refused it" {
    const cases = [_]struct { TestNode.Reply, usize }{
        .{ .drop, 1 },
        .{ .hang, 1 },
        .{ .{ .answer = .{ .bad_gateway, "" } }, 1 },
        .{ .{ .answer = .{ .too_many_requests, "" } }, 2 },
    };
    for ([_][]const u8{ "eth_sendTransaction", "eth_sendRawTransaction", "eth_getFilterChanges" }) |method| {
        for (cases) |case| {
            var node: TestNode = try .init(std.testing.io, &.{ case[0], test_success });
            defer node.listener.deinit(std.testing.io);
            const response = try testMethod(&node, method, .{
                .url = try node.url(),
                .timeout = if (case[0] == .hang) .fromMilliseconds(50) else .fromSeconds(30),
                .retry_delay = .zero,
            });
            defer response.deinit();
            try std.testing.expectEqual(case[1], node.served);
        }
    }
}

test "rejects a response over the size limit" {
    const text = "{\"id\":1,\"result\":\"0x1\"}";
    for ([_]usize{ text.len, text.len - 1 }) |limit| {
        var node: TestNode = try .init(std.testing.io, &.{.{ .answer = .{ .ok, text } }});
        defer node.listener.deinit(std.testing.io);
        const response = try testRequest(&node, .{ .url = try node.url(), .max_response_size = limit });
        defer response.deinit();
        if (limit == text.len) {
            try std.testing.expectEqualStrings("0x1", (try response.unwrap()).string);
        } else {
            try std.testing.expectEqual(@as(i64, -32603), response.outcome.err.code);
        }
    }
}

test "limits the size of a compressed response after it inflates" {
    // 64 KiB of spaces, then a response.
    const hex = "1f8b08000000000002ffedc1b10980301405c0553eafb6306de6d142b04a1404717717b9bb2a00000000000000000000" ++
        "000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000" ++
        "0000000000a87a736ce96dc9d8e77d5ee9599f96ef07ff16d68f17000100";
    var buffer: [hex.len / 2]u8 = undefined;
    const text = try std.fmt.hexToBytes(&buffer, hex);
    for ([_]usize{ 128 * 1024, 32 * 1024 }) |limit| {
        var node: TestNode = try .init(std.testing.io, &.{.{ .gzip = text }});
        defer node.listener.deinit(std.testing.io);
        const response = try testRequest(&node, .{ .url = try node.url(), .max_response_size = limit });
        defer response.deinit();
        try std.testing.expectEqual(limit == 128 * 1024, response.outcome == .result);
    }
}

test "does not retry answers from the node or permanent HTTP failures" {
    const cases = [_]struct { TestNode.Reply, i64 }{
        .{ .{ .answer = .{ .ok, "{\"id\":1,\"error\":{\"code\":-32601,\"message\":\"no\"}}" } }, -32601 },
        .{ .{ .answer = .{ .service_unavailable, "{\"error\":{\"code\":-32000,\"message\":\"no\"}}" } }, -32000 },
        .{ .{ .answer = .{ .ok, "<html>" } }, -32700 },
        .{ .{ .answer = .{ .ok, "{\"id\":9,\"result\":1}" } }, -32603 },
        .{ .{ .answer = .{ .unauthorized, "" } }, 4100 },
        .{ .{ .answer = .{ .bad_request, "bad" } }, -32603 },
        .{ .{ .answer = .{ .found, "" } }, -32603 },
    };
    for (cases) |case| {
        var node: TestNode = try .init(std.testing.io, &.{ case[0], test_success });
        defer node.listener.deinit(std.testing.io);
        const response = try testRequest(&node, .{ .url = try node.url(), .retry_delay = .zero });
        defer response.deinit();
        try std.testing.expectEqual(case[1], response.outcome.err.code);
        try std.testing.expectEqual(@as(usize, 1), node.served);
    }
}

test "reports the last failure when retries run out" {
    const cases = [_]struct { TestNode.Reply, i64, []const u8 }{
        .{ .{ .answer = .{ .bad_gateway, "upstream" } }, -32002, "HTTP 502: Bad Gateway" },
        .{ .hang, -32002, "Request timeout after 50ms" },
        .{ .drop, 4900, "Request failed: " },
    };
    for (cases) |case| {
        var node: TestNode = try .init(std.testing.io, &.{ case[0], case[0], test_success });
        defer node.listener.deinit(std.testing.io);
        const response = try testRequest(&node, .{
            .url = try node.url(),
            .timeout = if (case[0] == .hang) .fromMilliseconds(50) else .fromSeconds(30),
            .retries = 1,
            .retry_delay = .zero,
        });
        defer response.deinit();
        const err = response.outcome.err;
        try std.testing.expectEqual(case[1], err.code);
        try std.testing.expect(std.mem.startsWith(u8, err.message, case[2]));
        try std.testing.expectEqual(@as(usize, 2), node.served);
        if (case[0] == .answer) {
            try std.testing.expectEqual(@as(i64, 502), err.data.?.object.get("status").?.integer);
            try std.testing.expectEqualStrings("upstream", err.data.?.object.get("body").?.string);
        }
    }
}

test "canceling the caller stops the request" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var node: TestNode = try .init(io, &.{.hang});
    defer node.listener.deinit(io);
    var http: HttpProvider = try .init(gpa, io, .{ .url = try node.url() });
    defer http.deinit();
    var server = try io.concurrent(TestNode.run, .{ &node, io });
    defer node.stop(io, &server);
    var caller = try io.concurrent(Provider.getBlockNumber, .{ http.provider(), gpa });
    try io.sleep(.fromMilliseconds(50), .awake);
    try std.testing.expectError(error.Canceled, caller.cancel(io));
}

test "init rejects endpoints that are not HTTP" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    try std.testing.expectError(error.UnsupportedUriScheme, init(gpa, io, .{ .url = "ws://127.0.0.1" }));
    try std.testing.expectError(error.InvalidFormat, init(gpa, io, .{ .url = "not a url" }));
}
