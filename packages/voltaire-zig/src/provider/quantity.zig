//! JSON-RPC QUANTITY values: `0x`-prefixed hex without leading zeros.

const std = @import("std");

pub const ParseError = error{InvalidQuantity};

/// Read a QUANTITY as an unsigned integer. Accepts leading zeros, because some
/// nodes send them, and rejects values that do not fit in `T`.
pub fn parse(comptime T: type, value: std.json.Value) ParseError!T {
    const text = switch (value) {
        .string => |string| string,
        else => return error.InvalidQuantity,
    };
    if (text.len < 3 or !std.mem.startsWith(u8, text, "0x")) return error.InvalidQuantity;
    // parseInt also accepts '_' separators and signs.
    for (text[2..]) |digit| if (!std.ascii.isHex(digit)) return error.InvalidQuantity;
    return std.fmt.parseInt(T, text[2..], 16) catch error.InvalidQuantity;
}

/// Write an unsigned integer as a QUANTITY.
pub fn write(value: anytype, jws: anytype) !void {
    var buffer: [2 + 64]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, "0x{x}", .{@as(u256, value)}) catch return error.WriteFailed;
    try jws.write(text);
}

test "parse accepts quantities and rejects everything else" {
    const expectEqual = std.testing.expectEqual;
    try expectEqual(@as(u64, 0), try parse(u64, .{ .string = "0x0" }));
    try expectEqual(@as(u64, 1024), try parse(u64, .{ .string = "0x400" }));
    try expectEqual(@as(u64, 1), try parse(u64, .{ .string = "0x0001" }));
    try expectEqual(std.math.maxInt(u256), try parse(u256, .{ .string = "0x" ++ @as([64]u8, @splat('f')) }));

    const invalid = [_][]const u8{ "", "0x", "400", "0xg", "0x1_0", "0x-1", "0x+1", "0x10000000000000000" };
    for (invalid) |text| {
        try std.testing.expectError(error.InvalidQuantity, parse(u64, .{ .string = text }));
    }
    try std.testing.expectError(error.InvalidQuantity, parse(u64, .{ .integer = 1 }));
    try std.testing.expectError(error.InvalidQuantity, parse(u64, .null));
}
