//! Error returned by a node, or by the transport on its behalf.

const std = @import("std");

const RpcError = @This();

code: i64,
message: []const u8,
data: ?std.json.Value = null,

/// Codes from JSON-RPC 2.0, EIP-1193 and EIP-1474 that the transports produce.
pub const Code = struct {
    pub const parse_error = -32700;
    pub const method_not_found = -32601;
    pub const invalid_params = -32602;
    pub const internal_error = -32603;
    pub const resource_unavailable = -32002;
    pub const limit_exceeded = -32005;
    pub const unauthorized = 4100;
    pub const disconnected = 4900;
};

/// Read a JSON-RPC `error` member. Returns null if it is not an error object.
pub fn fromJson(value: std.json.Value) ?RpcError {
    const object = switch (value) {
        .object => |object| object,
        else => return null,
    };
    const code = object.get("code") orelse return null;
    const message = object.get("message") orelse return null;
    if (code != .integer or message != .string) return null;
    return .{ .code = code.integer, .message = message.string, .data = object.get("data") };
}

/// Whether the node does not implement the method. Nodes disagree on the code,
/// so this also reads the message.
pub fn isMethodNotFound(self: RpcError) bool {
    if (self.code == Code.method_not_found) return true;
    return self.mentions(&.{"method"}) and
        self.mentions(&.{ "not found", "not supported", "unsupported", "unknown", "does not exist" });
}

/// Whether the node refused a request because it covers too many blocks.
pub fn isBlockRangeTooLarge(self: RpcError) bool {
    if (self.code == Code.limit_exceeded) return true;
    return self.mentions(&.{ "block range", "too large", "limit exceeded", "query returned more than" });
}

fn mentions(self: RpcError, phrases: []const []const u8) bool {
    for (phrases) |phrase| {
        if (std.ascii.findIgnoreCase(self.message, phrase) != null) return true;
    }
    return false;
}

test "classification reads the code and the message" {
    const expect = std.testing.expect;
    try expect((RpcError{ .code = -32601, .message = "" }).isMethodNotFound());
    try expect((RpcError{ .code = -32000, .message = "Unknown Method eth_foo" }).isMethodNotFound());
    try expect((RpcError{ .code = -32600, .message = "Unsupported method: eth_foo" }).isMethodNotFound());
    try expect(!(RpcError{ .code = -32000, .message = "execution reverted" }).isMethodNotFound());
    try expect(!(RpcError{ .code = -32000, .message = "block 0x1 does not exist" }).isMethodNotFound());
    try expect((RpcError{ .code = -32005, .message = "" }).isBlockRangeTooLarge());
    try expect((RpcError{ .code = -32000, .message = "Query returned more than 10000 results" }).isBlockRangeTooLarge());
    try expect(!(RpcError{ .code = -32000, .message = "execution reverted" }).isBlockRangeTooLarge());
}
