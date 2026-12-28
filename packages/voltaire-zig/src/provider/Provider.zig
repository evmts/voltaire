//! Transport-independent JSON-RPC client.
//!
//! `request` returns the node's answer, including any error. The typed helpers
//! return values and map every failure to a Zig error.

const std = @import("std");
const primitives = @import("primitives");
const quantity = @import("quantity.zig");
const BlockTag = @import("block_tag.zig").BlockTag;
const CallRequest = @import("CallRequest.zig");
const Response = @import("Response.zig");
const Allocator = std.mem.Allocator;

const Provider = @This();

ptr: *anyopaque,
vtable: *const VTable,

pub const VTable = struct {
    /// `params` is JSON text. Must be safe to call from several tasks at once.
    request: *const fn (ptr: *anyopaque, gpa: Allocator, method: []const u8, params: []const u8) RequestError!Response,
};

/// Failures of the local system. Node and network failures are in `Response`.
pub const RequestError = Allocator.Error || std.Io.Cancelable || std.Io.ConcurrentError;

pub const QueryError = RequestError || error{
    /// The node or the transport reported an error. Call `request` to read it.
    RpcError,
    /// The node returned a value of the wrong type.
    InvalidResponse,
};

pub const Network = struct { chain_id: u64 };

/// Send a request. `params` is any value `std.json` writes as an array, such as
/// `.{ "latest", false }`. The caller must call `deinit` on the response.
pub fn request(self: Provider, gpa: Allocator, method: []const u8, params: anytype) RequestError!Response {
    const json = try std.json.Stringify.valueAlloc(gpa, params, .{});
    defer gpa.free(json);
    return self.vtable.request(self.ptr, gpa, method, json);
}

/// Same as `request`.
pub const send = request;

/// Chain the node serves (`eth_chainId`).
pub fn getNetwork(self: Provider, gpa: Allocator) QueryError!Network {
    return .{ .chain_id = try self.queryQuantity(u64, gpa, "eth_chainId", .{}) };
}

/// Number of the latest block (`eth_blockNumber`).
pub fn getBlockNumber(self: Provider, gpa: Allocator) QueryError!u64 {
    return self.queryQuantity(u64, gpa, "eth_blockNumber", .{});
}

/// Balance in wei (`eth_getBalance`).
pub fn getBalance(self: Provider, gpa: Allocator, address: primitives.Address, block: BlockTag) QueryError!u256 {
    const hex = address.toHex();
    return self.queryQuantity(u256, gpa, "eth_getBalance", .{ @as([]const u8, &hex), block });
}

/// Contract bytecode (`eth_getCode`). Empty if there is no contract. The caller owns the result.
pub fn getCode(self: Provider, gpa: Allocator, address: primitives.Address, block: BlockTag) QueryError![]u8 {
    const hex = address.toHex();
    return self.queryBytes(gpa, "eth_getCode", .{ @as([]const u8, &hex), block });
}

/// Run a call without a transaction (`eth_call`). The caller owns the return data.
/// A revert is `error.RpcError`.
pub fn call(self: Provider, gpa: Allocator, transaction: CallRequest, block: BlockTag) QueryError![]u8 {
    return self.queryBytes(gpa, "eth_call", .{ transaction, block });
}

/// Gas a transaction needs (`eth_estimateGas`).
pub fn estimateGas(self: Provider, gpa: Allocator, transaction: CallRequest) QueryError!u64 {
    return self.queryQuantity(u64, gpa, "eth_estimateGas", .{transaction});
}

/// Build a request message for a transport. `params` is JSON text. The caller owns the result.
pub fn encodeRequest(gpa: Allocator, id: u64, method: []const u8, params: []const u8) Allocator.Error![]u8 {
    return std.fmt.allocPrint(gpa, "{{\"jsonrpc\":\"2.0\",\"id\":{d},\"method\":{f},\"params\":{s}}}", .{
        id, std.json.fmt(method, .{}), params,
    });
}

fn queryQuantity(self: Provider, comptime T: type, gpa: Allocator, method: []const u8, params: anytype) QueryError!T {
    const response = try self.request(gpa, method, params);
    defer response.deinit();
    return quantity.parse(T, try response.unwrap()) catch error.InvalidResponse;
}

fn queryBytes(self: Provider, gpa: Allocator, method: []const u8, params: anytype) QueryError![]u8 {
    const response = try self.request(gpa, method, params);
    defer response.deinit();
    const text = switch (try response.unwrap()) {
        .string => |string| string,
        else => return error.InvalidResponse,
    };
    if (!std.mem.startsWith(u8, text, "0x") or text.len % 2 != 0) return error.InvalidResponse;
    const bytes = try gpa.alloc(u8, text.len / 2 - 1);
    errdefer gpa.free(bytes);
    _ = std.fmt.hexToBytes(bytes, text[2..]) catch return error.InvalidResponse;
    return bytes;
}

/// Answers one request and records what was asked.
const TestNode = struct {
    response: []const u8,
    method: []const u8 = "",
    params: [512]u8 = undefined,
    params_len: usize = 0,

    fn provider(self: *TestNode) Provider {
        return .{ .ptr = self, .vtable = &.{ .request = respond } };
    }

    fn respond(ptr: *anyopaque, gpa: Allocator, method: []const u8, params: []const u8) RequestError!Response {
        const self: *TestNode = @ptrCast(@alignCast(ptr));
        self.method = method;
        self.params_len = params.len;
        @memcpy(self.params[0..params.len], params);
        return .parse(gpa, self.response, 1);
    }

    fn expectSent(self: *const TestNode, method: []const u8, params: []const u8) !void {
        try std.testing.expectEqualStrings(method, self.method);
        try std.testing.expectEqualStrings(params, self.params[0..self.params_len]);
    }
};

const test_address: primitives.Address = .{ .bytes = @splat(0x11) };
const test_address_json = "\"0x" ++ @as([40]u8, @splat('1')) ++ "\"";

test "quantity helpers send the method and read the result" {
    const gpa = std.testing.allocator;
    var node: TestNode = .{ .response = "{\"result\":\"0x2a\"}" };
    const client = node.provider();

    try std.testing.expectEqual(Network{ .chain_id = 42 }, try client.getNetwork(gpa));
    try node.expectSent("eth_chainId", "[]");
    try std.testing.expectEqual(@as(u64, 42), try client.getBlockNumber(gpa));
    try node.expectSent("eth_blockNumber", "[]");
    try std.testing.expectEqual(@as(u256, 42), try client.getBalance(gpa, test_address, .{ .number = 1 }));
    try node.expectSent("eth_getBalance", "[" ++ test_address_json ++ ",\"0x1\"]");
    try std.testing.expectEqual(@as(u64, 42), try client.estimateGas(gpa, .{ .to = test_address }));
    try node.expectSent("eth_estimateGas", "[{\"to\":" ++ test_address_json ++ "}]");
}

test "byte helpers send the method and own the result" {
    const gpa = std.testing.allocator;
    var node: TestNode = .{ .response = "{\"result\":\"0x6001\"}" };
    const client = node.provider();

    const code = try client.getCode(gpa, test_address, .latest);
    defer gpa.free(code);
    try std.testing.expectEqualSlices(u8, &.{ 0x60, 0x01 }, code);
    try node.expectSent("eth_getCode", "[" ++ test_address_json ++ ",\"latest\"]");

    const returned = try client.call(gpa, .{ .to = test_address, .data = &.{0xff} }, .safe);
    defer gpa.free(returned);
    try std.testing.expectEqualSlices(u8, &.{ 0x60, 0x01 }, returned);
    try node.expectSent("eth_call", "[{\"to\":" ++ test_address_json ++ ",\"input\":\"0xff\"},\"safe\"]");

    node.response = "{\"result\":\"0x\"}";
    try std.testing.expectEqual(@as(usize, 0), (try client.getCode(gpa, test_address, .latest)).len);
}

test "helpers reject errors and values of the wrong type" {
    const gpa = std.testing.allocator;
    var node: TestNode = .{ .response = "{\"error\":{\"code\":3,\"message\":\"execution reverted\"}}" };
    const client = node.provider();
    try std.testing.expectError(error.RpcError, client.call(gpa, .{}, .latest));
    try std.testing.expectError(error.RpcError, client.getBlockNumber(gpa));

    for ([_][]const u8{ "null", "1", "\"0x\"", "\"latest\"" }) |result| {
        var buffer: [64]u8 = undefined;
        node.response = try std.fmt.bufPrint(&buffer, "{{\"result\":{s}}}", .{result});
        try std.testing.expectError(error.InvalidResponse, client.getBlockNumber(gpa));
    }
    for ([_][]const u8{ "null", "\"0x1\"", "\"0xzz\"", "\"6001\"" }) |result| {
        var buffer: [64]u8 = undefined;
        node.response = try std.fmt.bufPrint(&buffer, "{{\"result\":{s}}}", .{result});
        try std.testing.expectError(error.InvalidResponse, client.getCode(gpa, test_address, .latest));
    }
}
