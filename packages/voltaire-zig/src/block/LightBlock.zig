//! Fields that link blocks into a chain.

const std = @import("std");
const primitives = @import("primitives");
const quantity = @import("provider").quantity;

const LightBlock = @This();

number: u64,
hash: primitives.Hash.Hash,
parent_hash: primitives.Hash.Hash,
/// Unix time in seconds.
timestamp: u64,

/// Read a block that a node returned. Pending blocks are invalid: they have no hash.
pub fn fromJson(block: std.json.Value) error{InvalidBlock}!LightBlock {
    if (block != .object) return error.InvalidBlock;
    const object = block.object;
    return .{
        .number = quantity.parse(u64, object.get("number") orelse .null) catch return error.InvalidBlock,
        .hash = try parseHash(object.get("hash")),
        .parent_hash = try parseHash(object.get("parentHash")),
        .timestamp = quantity.parse(u64, object.get("timestamp") orelse .null) catch return error.InvalidBlock,
    };
}

/// Read a 32-byte hash from a JSON string.
pub fn parseHash(value: ?std.json.Value) error{InvalidBlock}!primitives.Hash.Hash {
    const text = switch (value orelse .null) {
        .string => |string| string,
        else => return error.InvalidBlock,
    };
    if (!std.mem.startsWith(u8, text, "0x")) return error.InvalidBlock;
    return primitives.Hash.fromHex(text) catch error.InvalidBlock;
}

test "fromJson reads the header fields and rejects incomplete blocks" {
    const gpa = std.testing.allocator;
    const hash_json = "\"0x" ++ @as([64]u8, @splat('a')) ++ "\"";
    const parent_json = "\"0x" ++ @as([64]u8, @splat('B')) ++ "\"";
    const valid = "{\"number\":\"0x10\",\"hash\":" ++ hash_json ++ ",\"parentHash\":" ++ parent_json ++ ",\"timestamp\":\"0x5\"}";
    const parsed = try std.json.parseFromSlice(std.json.Value, gpa, valid, .{});
    defer parsed.deinit();
    try std.testing.expectEqual(LightBlock{
        .number = 16,
        .hash = @splat(0xaa),
        .parent_hash = @splat(0xbb),
        .timestamp = 5,
    }, try fromJson(parsed.value));

    for ([_][]const u8{
        "null",
        "[]",
        "{}",
        "{\"number\":null,\"hash\":" ++ hash_json ++ ",\"parentHash\":" ++ hash_json ++ ",\"timestamp\":\"0x5\"}",
        "{\"number\":\"0x1\",\"hash\":null,\"parentHash\":" ++ hash_json ++ ",\"timestamp\":\"0x5\"}",
        "{\"number\":\"0x1\",\"hash\":" ++ hash_json ++ ",\"parentHash\":\"0xaa\",\"timestamp\":\"0x5\"}",
        "{\"number\":\"0x1\",\"hash\":" ++ hash_json ++ ",\"parentHash\":" ++ hash_json ++ "}",
    }) |json| {
        const invalid = try std.json.parseFromSlice(std.json.Value, gpa, json, .{});
        defer invalid.deinit();
        try std.testing.expectError(error.InvalidBlock, fromJson(invalid.value));
    }
}
