const std = @import("std");
const local = @import("local/eth/getBlockTransactionCountByNumber/eth_getBlockTransactionCountByNumber.zig");
const voltaire = @import("voltaire/src/eth/getBlockTransactionCountByNumber/eth_getBlockTransactionCountByNumber.zig");
const upstream = @import("json-rpc/src/eth/getBlockTransactionCountByNumber/eth_getBlockTransactionCountByNumber.zig");

fn parse(comptime T: type, allocator: std.mem.Allocator, input: []const u8) !T {
    const source = try std.json.parseFromSliceLeaky(std.json.Value, allocator, input, .{});
    return T.jsonParseFromValue(allocator, source, .{});
}

fn roundTrip(comptime T: type, allocator: std.mem.Allocator, input: []const u8) !void {
    const value = try parse(T, allocator, input);
    const encoded = try std.json.Stringify.valueAlloc(allocator, value, .{});
    try std.testing.expectEqualStrings(input, encoded);
}

test "block transaction count accepts tags and canonical block quantities" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    inline for (.{ local, voltaire, upstream }) |rpc| {
        inline for (.{ "latest", "earliest", "pending", "safe", "finalized", "0x0", "0xe8" }) |block| {
            try roundTrip(rpc.Params, allocator, "[\"" ++ block ++ "\"]");
        }
        try roundTrip(rpc.Result, allocator, "null");
        try roundTrip(rpc.Result, allocator, "\"0x8\"");
        try std.testing.expectError(error.UnexpectedToken, parse(rpc.Params, allocator, "[\"latest\",\"0x1\"]"));
    }
}

test "Voltaire requires one argument but leaves validation to higher layers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    try std.testing.expectError(error.UnexpectedToken, parse(local.Params, allocator, "[]"));
    try roundTrip(local.Params, allocator, "[232]");
    inline for (.{ voltaire, upstream }) |rpc| {
        try roundTrip(rpc.Params, allocator, "[]");
        try std.testing.expectError(error.UnexpectedToken, parse(rpc.Params, allocator, "[232]"));
    }
}
