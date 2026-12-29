//! Fuzz corpus and coverage-guided fuzz tests for Voltaire Zig primitives.
//!
//! Run corpus regression:  `zig build fuzz`
//! Run continuous fuzzer:  `zig build fuzz --fuzz`

const std = @import("std");
const primitives = @import("primitives");

const testing = std.testing;
const Rlp = primitives.Rlp;
const Hardfork = primitives.Hardfork;
const Hex = primitives.Hex;
const Address = primitives.Address;

fn fuzzInput(smith: *testing.Smith, buf: []u8) []const u8 {
    if (smith.in) |raw| return raw;
    return buf[0..smith.slice(buf)];
}

fn rlpBytesRoundTrip(_: void, smith: *testing.Smith) anyerror!void {
    var input_buf: [512]u8 = undefined;
    const input = fuzzInput(smith, &input_buf);
    const allocator = testing.allocator;

    const encoded = try Rlp.encode(allocator, input);
    defer allocator.free(encoded);

    const decoded = try Rlp.decode(allocator, encoded, false);
    defer decoded.data.deinit(allocator);

    try testing.expectEqual(@as(usize, 0), decoded.remainder.len);
    switch (decoded.data) {
        .String => |s| try testing.expectEqualSlices(u8, input, s),
        .List => return error.UnexpectedList,
    }
}

fn encodeRlpData(allocator: std.mem.Allocator, data: Rlp.Data) anyerror![]u8 {
    return switch (data) {
        .String => |s| Rlp.encode(allocator, s),
        .List => |items| blk: {
            var payload: std.ArrayList(u8) = .empty;
            defer payload.deinit(allocator);
            for (items) |item| {
                const encoded_item = try encodeRlpData(allocator, item);
                defer allocator.free(encoded_item);
                try payload.appendSlice(allocator, encoded_item);
            }
            var out: std.ArrayList(u8) = .empty;
            errdefer out.deinit(allocator);
            if (payload.items.len <= 55) {
                try out.append(allocator, @intCast(0xc0 + payload.items.len));
            } else {
                var len_buf: [8]u8 = undefined;
                var n = payload.items.len;
                var len_len: usize = 0;
                while (n > 0) : (n >>= 8) {
                    len_buf[7 - len_len] = @truncate(n & 0xff);
                    len_len += 1;
                }
                try out.append(allocator, @intCast(0xf7 + len_len));
                try out.appendSlice(allocator, len_buf[8 - len_len ..]);
            }
            try out.appendSlice(allocator, payload.items);
            break :blk try out.toOwnedSlice(allocator);
        },
    };
}

fn rlpArbitraryDecode(_: void, smith: *testing.Smith) anyerror!void {
    var input_buf: [512]u8 = undefined;
    const input = fuzzInput(smith, &input_buf);
    const allocator = testing.allocator;

    const decoded = Rlp.decode(allocator, input, false) catch return;
    defer decoded.data.deinit(allocator);

    const reencoded = try encodeRlpData(allocator, decoded.data);
    defer allocator.free(reencoded);
    try testing.expectEqualSlices(u8, input, reencoded);
}

fn hardforkParserInvariants(_: void, smith: *testing.Smith) anyerror!void {
    var input_buf: [64]u8 = undefined;
    const input = fuzzInput(smith, &input_buf);

    if (Hardfork.fromString(input)) |hf| {
        const canonical = hf.toString();
        const roundtrip = Hardfork.fromString(canonical) orelse return error.MissingCanonical;
        try testing.expectEqual(hf, roundtrip);
        try testing.expect(hf.isAtLeast(.FRONTIER));
        try testing.expect(Hardfork.BOGOTA.isAtLeast(hf));
        try testing.expectEqual(hf.isBefore(.CANCUN), !hf.isAtLeast(.CANCUN));
    }
}

fn hexAndAddressParsing(_: void, smith: *testing.Smith) anyerror!void {
    var input_buf: [128]u8 = undefined;
    const input = fuzzInput(smith, &input_buf);
    const allocator = testing.allocator;

    const encoded = try Hex.bytesToHex(allocator, input);
    defer allocator.free(encoded);
    const decoded = try Hex.hexToBytes(allocator, encoded);
    defer allocator.free(decoded);
    try testing.expectEqualSlices(u8, input, decoded);

    if (Address.fromHex(input)) |addr| {
        const hex_lower = addr.toHex();
        const reparsed = try Address.fromHex(&hex_lower);
        try testing.expect(addr.equals(reparsed));
    } else |_| {}
}

test "fuzz RLP bytes round-trip" {
    try testing.fuzz({}, rlpBytesRoundTrip, .{ .corpus = &.{
        "",
        "\x00",
        "\x7f",
        "\x80",
        "\xff",
        "dog",
        &(@as([55]u8, @splat('a'))),
        &(@as([56]u8, @splat('b'))),
        &(@as([256]u8, @splat('c'))),
    } });
}

test "fuzz RLP canonical decode and re-encode" {
    const non_canon_55 = [_]u8{ 0xb8, 0x37 } ++ @as([55]u8, @splat('a'));
    const canon_56 = [_]u8{ 0xb8, 0x38 } ++ @as([56]u8, @splat('a'));
    try testing.fuzz({}, rlpArbitraryDecode, .{ .corpus = &.{
        "",
        "\x00",
        "\x7f",
        "\x80",
        "\x81\x00",
        "\x81\x80",
        "\x83dog",
        "\xb8\x00",
        &non_canon_55,
        &canon_56,
        "\xc0",
        "\xc8\x83cat\x83dog",
        "\xf8\x00",
        "\xff",
    } });
}

test "fuzz Hardfork parser and total-order invariants" {
    try testing.fuzz({}, hardforkParserInvariants, .{ .corpus = &.{
        "",
        "Frontier",
        "Homestead",
        "DAO",
        "ConstantinopleFix",
        "Paris",
        "Shanghai",
        "Cancun",
        "Prague",
        "Osaka",
        "Amsterdam",
        "Glamsterdam",
        "Bogota",
        "Hegota",
        ">=Cancun",
        "not-a-fork",
    } });
}

test "fuzz Hex round-trip and Address parsing" {
    try testing.fuzz({}, hexAndAddressParsing, .{ .corpus = &.{
        "",
        "0x",
        "0x0000000000000000000000000000000000000000",
        "0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045",
        "0xffffffffffffffffffffffffffffffffffffffff",
        "0x1234",
        "not-hex",
    } });
}

fn erc1155BatchLayout(_: void, smith: *testing.Smith) !void {
    var buf: [513]u8 = undefined;
    const input = fuzzInput(smith, &buf);
    if (input.len > buf.len) return;
    const count = if (input.len == 0) 0 else input[0] % 9;
    var ids: [8]u256 = undefined;
    var amounts: [8]u256 = undefined;
    for (0..count) |i| {
        ids[i] = @as(u256, input[i % input.len]) << 248 | i;
        amounts[i] = ~ids[i];
    }
    var out: [1348]u8 = undefined;
    const encoded = try primitives.ERC1155.encodeSafeBatchTransferFrom(&out, @splat(1), @splat(2), ids[0..count], amounts[0..count], input);
    const args = encoded[4..];
    const offset = 160 + 2 * (1 + @as(usize, count)) * 32;
    try testing.expectEqual(@as(u256, offset), std.mem.readInt(u256, args[128..160], .big));
    try testing.expectEqual(@as(u256, input.len), std.mem.readInt(u256, args[offset..][0..32], .big));
    try testing.expectEqualSlices(u8, input, args[offset + 32 ..][0..input.len]);
    try testing.expect(std.mem.allEqual(u8, args[offset + 32 + input.len ..], 0));
}

test "fuzz ERC1155 batch pairs and dynamic byte padding" {
    try testing.fuzz({}, erc1155BatchLayout, .{ .corpus = &.{
        "",                      "\x00",                   "\x08", "\xff\x01\x02", &@as([31]u8, @splat(7)), &@as([32]u8, @splat(8)),
        &@as([33]u8, @splat(9)), &@as([513]u8, @splat(8)),
    } });
}
