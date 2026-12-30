//! Transaction fields for `eth_call` and `eth_estimateGas`. Null fields are not sent.

const std = @import("std");
const primitives = @import("primitives");
const quantity = @import("quantity.zig");

const CallRequest = @This();

from: ?primitives.Address = null,
/// Omit to simulate contract creation.
to: ?primitives.Address = null,
gas: ?u64 = null,
gas_price: ?u256 = null,
max_fee_per_gas: ?u256 = null,
max_priority_fee_per_gas: ?u256 = null,
value: ?u256 = null,
nonce: ?u64 = null,
/// Call data, or init code for contract creation.
data: ?[]const u8 = null,

pub fn jsonStringify(self: CallRequest, jws: anytype) !void {
    try jws.beginObject();
    inline for (.{ .{ "from", self.from }, .{ "to", self.to } }) |field| {
        if (field[1]) |address| {
            try jws.objectField(field[0]);
            const text = address.toHex();
            try jws.write(@as([]const u8, &text));
        }
    }
    inline for (.{
        .{ "gas", self.gas },
        .{ "gasPrice", self.gas_price },
        .{ "maxFeePerGas", self.max_fee_per_gas },
        .{ "maxPriorityFeePerGas", self.max_priority_fee_per_gas },
        .{ "value", self.value },
        .{ "nonce", self.nonce },
    }) |field| {
        if (field[1]) |number| {
            try jws.objectField(field[0]);
            try quantity.write(number, jws);
        }
    }
    if (self.data) |data| {
        try jws.objectField("input");
        try jws.print("\"0x{x}\"", .{data});
    }
    try jws.endObject();
}

test "only set fields are sent, as hex" {
    const gpa = std.testing.allocator;
    const cases = [_]struct { CallRequest, []const u8 }{
        .{ .{}, "{}" },
        .{
            .{ .to = .{ .bytes = @splat(0x11) }, .data = &.{ 0x06, 0xfd } },
            "{\"to\":\"0x" ++ @as([40]u8, @splat('1')) ++ "\",\"input\":\"0x06fd\"}",
        },
        .{
            .{
                .from = .{ .bytes = @splat(0xaa) },
                .gas = 21000,
                .gas_price = 1,
                .max_fee_per_gas = 2,
                .max_priority_fee_per_gas = 3,
                .value = std.math.maxInt(u256),
                .nonce = 0,
                .data = "",
            },
            "{\"from\":\"0x" ++ @as([40]u8, @splat('a')) ++ "\",\"gas\":\"0x5208\",\"gasPrice\":\"0x1\",\"maxFeePerGas\":\"0x2\"," ++
                "\"maxPriorityFeePerGas\":\"0x3\",\"value\":\"0x" ++ @as([64]u8, @splat('f')) ++ "\",\"nonce\":\"0x0\",\"input\":\"0x\"}",
        },
    };
    for (cases) |case| {
        const json = try std.json.Stringify.valueAlloc(gpa, case[0], .{});
        defer gpa.free(json);
        try std.testing.expectEqualStrings(case[1], json);
    }
}
