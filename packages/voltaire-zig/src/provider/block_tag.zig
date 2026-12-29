const std = @import("std");
const primitives = @import("primitives");
const quantity = @import("quantity.zig");

/// Block that a state query reads from.
pub const BlockTag = union(enum) {
    latest,
    earliest,
    pending,
    safe,
    finalized,
    number: u64,
    /// Sent as an EIP-1898 `{ "blockHash": ... }` object.
    hash: primitives.Hash.Hash,

    pub fn jsonStringify(self: BlockTag, jws: anytype) !void {
        switch (self) {
            .number => |number| try quantity.write(number, jws),
            .hash => |hash| {
                const text = "0x" ++ std.fmt.bytesToHex(hash, .lower);
                try jws.write(.{ .blockHash = @as([]const u8, text) });
            },
            else => |tag| try jws.write(@tagName(tag)),
        }
    }
};

test "tags, numbers and hashes serialize to JSON-RPC block parameters" {
    const gpa = std.testing.allocator;
    const cases = [_]struct { BlockTag, []const u8 }{
        .{ .latest, "\"latest\"" },
        .{ .earliest, "\"earliest\"" },
        .{ .pending, "\"pending\"" },
        .{ .safe, "\"safe\"" },
        .{ .finalized, "\"finalized\"" },
        .{ .{ .number = 0 }, "\"0x0\"" },
        .{ .{ .number = 18_000_000 }, "\"0x112a880\"" },
        .{ .{ .hash = @splat(0xaa) }, "{\"blockHash\":\"0x" ++ @as([64]u8, @splat('a')) ++ "\"}" },
    };
    for (cases) |case| {
        const json = try std.json.Stringify.valueAlloc(gpa, case[0], .{});
        defer gpa.free(json);
        try std.testing.expectEqualStrings(case[1], json);
    }
}
