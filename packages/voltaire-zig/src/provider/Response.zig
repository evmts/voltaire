//! Outcome of a JSON-RPC request, and the memory that holds it.

const std = @import("std");
const RpcError = @import("RpcError.zig");
const Allocator = std.mem.Allocator;

const Response = @This();

arena: *std.heap.ArenaAllocator,
outcome: Outcome,

pub const Outcome = union(enum) {
    result: std.json.Value,
    err: RpcError,
};

pub fn deinit(self: Response) void {
    const gpa = self.arena.child_allocator;
    self.arena.deinit();
    gpa.destroy(self.arena);
}

/// The result, or `error.RpcError`. Read `outcome` for the node's message.
pub fn unwrap(self: Response) error{RpcError}!std.json.Value {
    return switch (self.outcome) {
        .result => |result| result,
        .err => error.RpcError,
    };
}

/// Build a response for a failure the node did not report itself.
pub fn initError(gpa: Allocator, code: i64, comptime format: []const u8, args: anytype) Allocator.Error!Response {
    const arena = try createArena(gpa);
    errdefer destroyArena(arena);
    const message = try std.fmt.allocPrint(arena.allocator(), format, args);
    return .{ .arena = arena, .outcome = .{ .err = .{ .code = code, .message = message } } };
}

/// Read a response message that answers request `id`. A body that is not a valid
/// response becomes an error.
pub fn parse(gpa: Allocator, body: []const u8, id: u64) Allocator.Error!Response {
    const arena = try createArena(gpa);
    errdefer destroyArena(arena);
    const message = parseJson(arena, body) catch |err| switch (err) {
        error.OutOfMemory => |e| return e,
        else => return .{ .arena = arena, .outcome = .{ .err = .{
            .code = RpcError.Code.parse_error,
            .message = "Invalid JSON in RPC response",
        } } },
    };
    return .{ .arena = arena, .outcome = outcomeOf(message, id) };
}

/// Read a parsed message as the answer to request `id`.
pub fn outcomeOf(message: std.json.Value, id: u64) Outcome {
    const invalid: Outcome = .{ .err = .{
        .code = RpcError.Code.internal_error,
        .message = "Invalid JSON-RPC response format",
    } };
    if (message != .object) return invalid;
    if (nodeError(message)) |err| return .{ .err = err };
    // Nodes send a null ID when they could not read the request's ID.
    const answers_request = switch (message.object.get("id") orelse .null) {
        .null => true,
        .integer => |value| value == id,
        else => false,
    };
    const result = message.object.get("result") orelse return invalid;
    return if (answers_request) .{ .result = result } else invalid;
}

/// The error object in a parsed message, if it has one.
pub fn nodeError(message: std.json.Value) ?RpcError {
    if (message != .object) return null;
    return RpcError.fromJson(message.object.get("error") orelse return null);
}

pub fn createArena(gpa: Allocator) Allocator.Error!*std.heap.ArenaAllocator {
    const arena = try gpa.create(std.heap.ArenaAllocator);
    arena.* = .init(gpa);
    return arena;
}

pub fn destroyArena(arena: *std.heap.ArenaAllocator) void {
    const gpa = arena.child_allocator;
    arena.deinit();
    gpa.destroy(arena);
}

/// Parse JSON whose strings do not point into `body`.
pub fn parseJson(
    arena: *std.heap.ArenaAllocator,
    body: []const u8,
) std.json.ParseError(std.json.Scanner)!std.json.Value {
    return std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), body, .{ .allocate = .alloc_always });
}

test "parse returns results, node errors and protocol errors" {
    const gpa = std.testing.allocator;
    const Expected = union(enum) { result: []const u8, code: i64 };
    const cases = [_]struct { []const u8, Expected }{
        .{ "{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":\"0x1\"}", .{ .result = "0x1" } },
        .{ "{\"id\":null,\"result\":\"0x1\"}", .{ .result = "0x1" } },
        .{ "{\"result\":\"0x1\"}", .{ .result = "0x1" } },
        .{ "{\"id\":7,\"error\":{\"code\":-32601,\"message\":\"no\"}}", .{ .code = -32601 } },
        .{ "{\"id\":null,\"error\":{\"code\":-32600,\"message\":\"no\"}}", .{ .code = -32600 } },
        .{ "{\"id\":8,\"result\":\"0x1\"}", .{ .code = -32603 } },
        .{ "{\"id\":\"7\",\"result\":\"0x1\"}", .{ .code = -32603 } },
        .{ "{\"id\":7}", .{ .code = -32603 } },
        .{ "{\"id\":7,\"error\":\"no\"}", .{ .code = -32603 } },
        .{ "[]", .{ .code = -32603 } },
        .{ "null", .{ .code = -32603 } },
        .{ "<html>", .{ .code = -32700 } },
        .{ "", .{ .code = -32700 } },
    };
    for (cases) |case| {
        const response = try parse(gpa, case[0], 7);
        defer response.deinit();
        switch (case[1]) {
            .result => |expected| try std.testing.expectEqualStrings(expected, (try response.unwrap()).string),
            .code => |expected| {
                try std.testing.expectError(error.RpcError, response.unwrap());
                try std.testing.expectEqual(expected, response.outcome.err.code);
            },
        }
    }
}

test "a null result is a result" {
    const response = try parse(std.testing.allocator, "{\"id\":7,\"result\":null}", 7);
    defer response.deinit();
    try std.testing.expectEqual(std.json.Value.null, try response.unwrap());
}

fn parseUnderOom(gpa: Allocator) !void {
    const response = try parse(gpa, "{\"id\":7,\"result\":{\"a\":[1,\"b\"]}}", 7);
    response.deinit();
}

test "parse frees everything when an allocation fails" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, parseUnderOom, .{});
}
