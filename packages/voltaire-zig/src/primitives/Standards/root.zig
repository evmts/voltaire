//! ERC contract bindings and cross-standard ABI round trips.
const std = @import("std");
pub const ERC20 = @import("ERC20.zig");
pub const ERC165 = @import("ERC165.zig");
pub const ERC721 = @import("ERC721.zig");
pub const ERC1155 = @import("ERC1155.zig");

const expect = std.testing.expect;
const eq = std.testing.expectEqual;
const bad = std.testing.expectError;
const same = std.testing.expectEqualSlices;
const Address = [20]u8;
const Word = [32]u8;
fn addr(n: u8) Address {
    return @splat(n);
}
fn word(n: u256) Word {
    var buf: Word = undefined;
    std.mem.writeInt(u256, &buf, n, .big);
    return buf;
}
fn topic(comptime hex: []const u8) Word {
    return comptime blk: {
        @setEvalBranchQuota(5000);
        if (hex.len != 64) @compileError("expected 32 bytes");
        var result: Word = undefined;
        _ = std.fmt.hexToBytes(&result, hex) catch @compileError("bad hex");
        break :blk result;
    };
}
fn addressTopic(a: Address) Word {
    return @as([12]u8, @splat(0)) ++ a;
}

const ref_value: u256 = 0x0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20;
const ref_value_hex = "0102030405060708090a0b0c0d0e0f10" ++ "1112131415161718191a1b1c1d1e1f20";
const ref_pad_hex = "00000000" ++ "00000000" ++ "00000000";
const ref_addr11_hex = ref_pad_hex ++ "11111111" ++ "11111111" ++ "11111111" ++ "11111111" ++ "11111111";
const ref_addr22_hex = ref_pad_hex ++ "22222222" ++ "22222222" ++ "22222222" ++ "22222222" ++ "22222222";

test "ERC20 encodeTransfer matches reference calldata" {
    var out: [68]u8 = undefined;
    const got = try ERC20.encodeTransfer(&out, addr(0x11), ref_value);
    try eq(@as(usize, 68), got.len);
    try same(u8, "\xa9\x05\x9c\xbb", got[0..4]);
    try same(u8, &topic(ref_addr11_hex), got[4..36]);
    try same(u8, &topic(ref_value_hex), got[36..68]);
    try bad(error.BufferTooSmall, ERC20.encodeTransfer(out[0..67], addr(0x11), ref_value));
}

test "ERC20 encodeTransferFrom matches reference calldata" {
    var out: [100]u8 = undefined;
    const got = try ERC20.encodeTransferFrom(&out, addr(0x11), addr(0x22), ref_value);
    try eq(@as(usize, 100), got.len);
    try same(u8, "\x23\xb8\x72\xdd", got[0..4]);
    try same(u8, &topic(ref_addr11_hex), got[4..36]);
    try same(u8, &topic(ref_addr22_hex), got[36..68]);
    try same(u8, &topic(ref_value_hex), got[68..100]);
    try bad(error.BufferTooSmall, ERC20.encodeTransferFrom(out[0..99], addr(0x11), addr(0x22), ref_value));
}

test "ERC20 encodeBalanceOf uses only the needed output bytes" {
    var out: [40]u8 = @splat(0xaa);
    const got = try ERC20.encodeBalanceOf(&out, addr(0x22));
    try eq(@as(usize, 36), got.len);
    try same(u8, "\x70\xa0\x82\x31", got[0..4]);
    try same(u8, &topic(ref_addr22_hex), got[4..36]);
    try same(u8, "\xaa\xaa\xaa\xaa", out[36..40]);
    try bad(error.BufferTooSmall, ERC20.encodeBalanceOf(out[0..35], addr(0x22)));
}

test "ERC20 encodeApprove matches reference calldata" {
    var out: [68]u8 = undefined;
    const got = try ERC20.encodeApprove(&out, addr(0x22), ref_value);
    try eq(@as(usize, 68), got.len);
    try same(u8, "\x09\x5e\xa7\xb3", got[0..4]);
    try same(u8, &topic(ref_addr22_hex), got[4..36]);
    try same(u8, &topic(ref_value_hex), got[36..68]);
    try bad(error.BufferTooSmall, ERC20.encodeApprove(out[0..67], addr(0x22), ref_value));
}

test "ERC20 encodeAllowance orders owner before spender" {
    var out: [68]u8 = undefined;
    const got = try ERC20.encodeAllowance(&out, addr(0x11), addr(0x22));
    try eq(@as(usize, 68), got.len);
    try same(u8, "\xdd\x62\xed\x3e", got[0..4]);
    try same(u8, &topic(ref_addr11_hex), got[4..36]);
    try same(u8, &topic(ref_addr22_hex), got[36..68]);
    try bad(error.BufferTooSmall, ERC20.encodeAllowance(out[0..67], addr(0x11), addr(0x22)));
}

test "ERC20 uint256 results decode and reject short words" {
    const data = topic(ref_value_hex);
    try eq(ref_value, try ERC20.decodeBalanceOfResult(&data));
    try eq(ref_value, try ERC20.decodeAllowanceResult(&data));
    try bad(error.InvalidEncoding, ERC20.decodeBalanceOfResult(data[0..31]));
    try bad(error.InvalidEncoding, ERC20.decodeAllowanceResult(data[0..31]));
}

test "ERC20 bool results accept only canonical words" {
    const yes = word(1);
    const no = word(0);
    const two = word(2);
    inline for (.{ ERC20.decodeTransferResult, ERC20.decodeTransferFromResult, ERC20.decodeApproveResult }) |decode| {
        try expect(try decode(&yes));
        try expect(!try decode(&no));
        try bad(error.InvalidEncoding, decode(&two));
        try bad(error.InvalidEncoding, decode(yes[0..31]));
    }
}

test "ERC165 supportsInterface right-pads id and decodes bool" {
    var out: [36]u8 = undefined;
    const got = try ERC165.encodeSupportsInterface(&out, .{ 0x80, 0xac, 0x58, 0xcd });
    try same(u8, "\x01\xff\xc9\xa7\x80\xac\x58\xcd", got[0..8]);
    try same(u8, &@as([28]u8, @splat(0)), got[8..]);
    try bad(error.BufferTooSmall, ERC165.encodeSupportsInterface(out[0..35], .{ 0x80, 0xac, 0x58, 0xcd }));
    const yes = word(1);
    try expect(try ERC165.decodeSupportsInterface(&yes));
    try expect(!try ERC165.decodeSupportsInterface(&word(0)));
    try bad(error.InvalidEncoding, ERC165.decodeSupportsInterface(&word(2)));
    try bad(error.InvalidEncoding, ERC165.decodeSupportsInterface(yes[0..31]));
}

test "ERC721 ownerOf calldata and address result" {
    var out: [36]u8 = undefined;
    const got = try ERC721.encodeOwnerOf(&out, ref_value);
    try same(u8, "\x63\x52\x21\x1e", got[0..4]);
    try same(u8, &topic(ref_value_hex), got[4..]);
    try bad(error.BufferTooSmall, ERC721.encodeOwnerOf(out[0..35], ref_value));
    var data = topic(ref_addr11_hex);
    try eq(addr(0x11), try ERC721.decodeOwnerOfResult(&data));
    try bad(error.InvalidEncoding, ERC721.decodeOwnerOfResult(data[0..31]));
    data[11] = 1;
    try bad(error.InvalidEncoding, ERC721.decodeOwnerOfResult(&data));
}

test "ERC721 tokenURI calldata and string result" {
    var out: [36]u8 = undefined;
    const got = try ERC721.encodeTokenURI(&out, ref_value);
    try same(u8, "\xc8\x7b\x56\xdd", got[0..4]);
    try same(u8, &topic(ref_value_hex), got[4..]);
    try bad(error.BufferTooSmall, ERC721.encodeTokenURI(out[0..35], ref_value));
    var data: [96]u8 = @splat(0);
    data[31] = 0x20;
    data[63] = 18;
    @memcpy(data[64..82], "ipfs://voltaire/42");
    try same(u8, "ipfs://voltaire/42", try ERC721.decodeTokenURIResult(&data));
    try bad(error.InvalidEncoding, ERC721.decodeTokenURIResult(data[0..31]));
    try bad(error.InvalidEncoding, ERC721.decodeTokenURIResult(data[0..64]));
}
const ev_transfer = "ddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef";
const ev_approval = "8c5be1e5ebec7d5bd14f71427d1e84f3dd0314c0f7b2291e5b200ac8c7c3b925";
const ev_approval_all = "17307eab39ab6107e8899845ad3d59bd9653f200f220920489ca2b5937696c31";
const ev_single = "c3d58168c5ae7397731d063d5bbf3d657854427343f4c083240f7aacaa2d0f62";

test "events: ERC20 Transfer decodes reference bytes" {
    const from = topic("000000000000000000000000000102030405060708090a0b0c0d0e0f10111213");
    const to = topic("000000000000000000000000f0e0d0c0b0a090807060504030201000ffeeddcc");
    const data = topic("0000000000000000000000000000000000000000000000000de0b6b3a7640000");
    const e = try ERC20.decodeTransferEvent(&.{ topic(ev_transfer), from, to }, &data);
    try same(u8, from[12..], &e.from);
    try same(u8, to[12..], &e.to);
    try eq(@as(u256, 1_000_000_000_000_000_000), e.value);
}

test "events: ERC20 Approval decodes maximum value" {
    const data: Word = @splat(0xff);
    const e = try ERC20.decodeApprovalEvent(&.{ topic(ev_approval), addressTopic(addr(0x11)), addressTopic(addr(0x22)) }, &data);
    try eq(addr(0x11), e.owner);
    try eq(addr(0x22), e.spender);
    try eq(@as(u256, std.math.maxInt(u256)), e.value);
}

test "events: ERC721 Transfer decodes indexed token id" {
    const id = topic("0100000000000000000000000000000000000000000000000000000000000002");
    const e = try ERC721.decodeTransferEvent(&.{ topic(ev_transfer), addressTopic(addr(0)), addressTopic(addr(0x33)), id }, &.{});
    try eq(addr(0), e.from);
    try eq(addr(0x33), e.to);
    try eq((@as(u256, 1) << 248) + 2, e.token_id);
}

test "events: ERC721 Approval decodes cleared approval" {
    const e = try ERC721.decodeApprovalEvent(&.{ topic(ev_approval), addressTopic(addr(0x44)), addressTopic(addr(0)), word(258) }, &.{});
    try eq(addr(0x44), e.owner);
    try eq(addr(0), e.approved);
    try eq(@as(u256, 258), e.token_id);
}

test "events: ApprovalForAll shares one shape across ERC721 and ERC1155" {
    const topics = [_]Word{ topic(ev_approval_all), addressTopic(addr(0x55)), addressTopic(addr(0x66)) };
    inline for (.{ ERC721, ERC1155 }) |Standard| {
        for ([_]bool{ false, true }) |approved| {
            const data = word(@intFromBool(approved));
            const e = try Standard.decodeApprovalForAllEvent(&topics, &data);
            try eq(addr(0x55), e.owner);
            try eq(addr(0x66), e.operator);
            try eq(approved, e.approved);
        }
        try bad(error.InvalidEncoding, Standard.decodeApprovalForAllEvent(&topics, &word(2)));
        try bad(error.InvalidEncoding, Standard.decodeApprovalForAllEvent(topics[0..2], &word(1)));
    }
}

test "events: ERC1155 TransferSingle decodes topics and data in order" {
    const topics = [_]Word{ topic(ev_single), addressTopic(addr(1)), addressTopic(addr(2)), addressTopic(addr(3)) };
    const data = word(0x1234) ++ word(99);
    const e = try ERC1155.decodeTransferSingleEvent(&topics, &data);
    try eq(addr(1), e.operator);
    try eq(addr(2), e.from);
    try eq(addr(3), e.to);
    try eq(@as(u256, 0x1234), e.id);
    try eq(@as(u256, 99), e.value);
}

test "events: ERC20 and ERC721 reject each other's log shape" {
    const a = addressTopic(addr(1));
    const b = addressTopic(addr(2));
    const data = word(7);
    const transfer = [_]Word{ topic(ev_transfer), a, b, word(7) };
    const approval = [_]Word{ topic(ev_approval), a, b, word(7) };
    try bad(error.InvalidEncoding, ERC20.decodeTransferEvent(&transfer, &.{}));
    try bad(error.InvalidEncoding, ERC20.decodeApprovalEvent(&approval, &.{}));
    try bad(error.InvalidEncoding, ERC721.decodeTransferEvent(transfer[0..3], &data));
    try bad(error.InvalidEncoding, ERC721.decodeApprovalEvent(approval[0..3], &data));
}

test "events: decoders reject a wrong signature topic" {
    const a = addressTopic(addr(1));
    const data = word(1);
    try bad(error.InvalidEncoding, ERC20.decodeTransferEvent(&.{ topic(ev_approval), a, a }, &data));
    try bad(error.InvalidEncoding, ERC20.decodeApprovalEvent(&.{ topic(ev_transfer), a, a }, &data));
    try bad(error.InvalidEncoding, ERC721.decodeTransferEvent(&.{ topic(ev_approval), a, a, word(1) }, &.{}));
    try bad(error.InvalidEncoding, ERC721.decodeApprovalForAllEvent(&.{ topic(ev_approval), a, a }, &data));
    try bad(error.InvalidEncoding, ERC1155.decodeTransferSingleEvent(&.{ topic(ev_transfer), a, a, a }, &(word(1) ++ word(2))));
}

test "events: decoders reject missing topics" {
    const a = addressTopic(addr(1));
    const data = word(1);
    try bad(error.InvalidEncoding, ERC20.decodeTransferEvent(&.{}, &data));
    try bad(error.InvalidEncoding, ERC20.decodeTransferEvent(&.{ topic(ev_transfer), a }, &data));
    try bad(error.InvalidEncoding, ERC721.decodeApprovalEvent(&.{topic(ev_approval)}, &.{}));
    try bad(error.InvalidEncoding, ERC1155.decodeTransferSingleEvent(&.{ topic(ev_single), a, a }, &(word(1) ++ word(2))));
}

test "events: decoders reject truncated data" {
    const a = addressTopic(addr(1));
    const data = word(1) ++ word(2);
    try bad(error.InvalidEncoding, ERC20.decodeTransferEvent(&.{ topic(ev_transfer), a, a }, data[0..31]));
    try bad(error.InvalidEncoding, ERC20.decodeApprovalEvent(&.{ topic(ev_approval), a, a }, &.{}));
    try bad(error.InvalidEncoding, ERC1155.decodeTransferSingleEvent(&.{ topic(ev_single), a, a, a }, data[0..32]));
    try bad(error.InvalidEncoding, ERC1155.decodeTransferSingleEvent(&.{ topic(ev_single), a, a, a }, data[0..63]));
}
const ev_batch = "4a39dc06d4c0dbc64b70af90fd698a233a518aa5d07e595d983b8c0526c8f7fb";
const ev_uri = "6bb7ff708619ba0610cba295a58592e0451dee2622938c8755667688daf3529b";

test "ERC721 distinguishes no data argument from an empty bytes argument" {
    var out: [164]u8 = @splat(0xaa);
    const args = addressTopic(addr(1)) ++ addressTopic(addr(2)) ++ word(5);
    try same(u8, &("\x42\x84\x2e\x0e".* ++ args), try ERC721.encodeSafeTransferFrom(&out, addr(1), addr(2), 5, null));
    try same(u8, &("\xb8\x8d\x4f\xde".* ++ args ++ word(128) ++ word(0)), try ERC721.encodeSafeTransferFrom(&out, addr(1), addr(2), 5, ""));
}

test "ERC1155 single balance uses the NFT id and decodes a full word" {
    var out: [68]u8 = undefined;
    const expected = "\x00\xfd\xd5\x8e".* ++ addressTopic(addr(0x99)) ++ word(0x4567);
    try same(u8, &expected, try ERC1155.encodeBalanceOf(&out, addr(0x99), 0x4567));
    try eq(ref_value, try ERC1155.decodeBalanceOfResult(&word(ref_value)));
}

test "ERC1155 batch balance pairs owners and token IDs by position" {
    var out: [260]u8 = undefined;
    const encoded = try ERC1155.encodeBalanceOfBatch(&out, &.{ addr(1), addr(2) }, &.{ 3, 4 });
    const expected = "\x4e\x12\x73\xf4".* ++ word(64) ++ word(160) ++ word(2) ++ addressTopic(addr(1)) ++ addressTopic(addr(2)) ++ word(2) ++ word(3) ++ word(4);
    try same(u8, &expected, encoded);
    const result = word(32) ++ word(2) ++ word(ref_value) ++ word(0);
    const balances = try ERC1155.decodeBalanceOfBatchResult(&result);
    try eq(@as(usize, 2), balances.len());
    try eq(ref_value, balances.get(0).?);
    try eq(@as(u256, 0), balances.get(1).?);
    try eq(@as(?u256, null), balances.get(2));
}

test "ERC1155 empty balance arrays are valid" {
    var out: [132]u8 = undefined;
    const encoded = try ERC1155.encodeBalanceOfBatch(&out, &.{}, &.{});
    try same(u8, &(word(64) ++ word(96) ++ word(0) ++ word(0)), encoded[4..]);
    const result = word(32) ++ word(0);
    try eq(@as(usize, 0), (try ERC1155.decodeBalanceOfBatchResult(&result)).len());
}

test "ERC1155 malformed batch results do not truncate offsets or counts" {
    const huge = word(std.math.maxInt(u256));
    try bad(error.InvalidEncoding, ERC1155.decodeBalanceOfBatchResult(&(word(32) ++ huge)));
    try bad(error.InvalidEncoding, ERC1155.decodeBalanceOfBatchResult(&(huge ++ word(0))));
    try bad(error.InvalidEncoding, ERC1155.decodeBalanceOfBatchResult(&(word(32) ++ word(2) ++ word(1))));
    try bad(error.InvalidEncoding, ERC1155.decodeBalanceOfBatchResult(&(word(32) ++ word(0) ++ word(1))));
}

test "ERC1155 length errors leave the entire buffer untouched" {
    var out: [512]u8 = @splat(0xd3);
    const original = out;
    try bad(error.LengthMismatch, ERC1155.encodeBalanceOfBatch(&out, &.{addr(1)}, &.{}));
    try bad(error.LengthMismatch, ERC1155.encodeSafeBatchTransferFrom(&out, addr(1), addr(2), &.{ 1, 2 }, &.{3}, ""));
    try bad(error.BufferTooSmall, ERC1155.encodeSafeBatchTransferFrom(out[0..323], addr(1), addr(2), &.{1}, &.{2}, ""));
    try eq(original, out);
}

test "ERC1155 TransferBatch returns borrowed arrays and preserves topic order" {
    const topics = [_]Word{ topic(ev_batch), addressTopic(addr(3)), addressTopic(addr(4)), addressTopic(addr(5)) };
    const data = word(64) ++ word(160) ++ word(2) ++ word(1) ++ word(ref_value) ++ word(2) ++ word(99) ++ word(100);
    const event = try ERC1155.decodeTransferBatchEvent(&topics, &data);
    try eq(addr(3), event.operator);
    try eq(addr(4), event.from);
    try eq(addr(5), event.to);
    try eq(@as(u256, 1), event.ids.get(0).?);
    try eq(ref_value, event.ids.get(1).?);
    try eq(@as(u256, 99), event.values.get(0).?);
    try eq(@as(u256, 100), event.values.get(1).?);
    try expect(event.ids.bytes.ptr == data[96..].ptr);
    for (0..data.len) |i| try bad(error.InvalidEncoding, ERC1155.decodeTransferBatchEvent(&topics, data[0..i]));
}

test "ERC1155 TransferBatch rejects overlapping arrays, length mismatch and trailing data" {
    const topics = [_]Word{ topic(ev_batch), addressTopic(addr(0)), addressTopic(addr(1)), addressTopic(addr(2)) };
    try bad(error.InvalidEncoding, ERC1155.decodeTransferBatchEvent(&topics, &(word(64) ++ word(64) ++ word(0) ++ word(0))));
    try bad(error.LengthMismatch, ERC1155.decodeTransferBatchEvent(&topics, &(word(64) ++ word(96) ++ word(0) ++ word(1) ++ word(1))));
    try bad(error.InvalidEncoding, ERC1155.decodeTransferBatchEvent(&topics, &(word(64) ++ word(96) ++ word(0) ++ word(0) ++ word(0))));
}

test "ERC1155 URI validates the string offset, length, UTF-8 and trailing padding" {
    const topics = [_]Word{ topic(ev_uri), word(5) };
    var data: [96]u8 = @splat(0);
    data[31] = 32;
    data[63] = 2;
    data[64..66].* = "ok".*;
    const event = try ERC1155.decodeURIEvent(&topics, &data);
    try eq(@as(u256, 5), event.id);
    try same(u8, "ok", event.value);
    data[95] = 1;
    try bad(error.InvalidEncoding, ERC1155.decodeURIEvent(&topics, &data));
    data[95] = 0;
    data[64] = 0xff;
    try bad(error.InvalidEncoding, ERC1155.decodeURIEvent(&topics, &data));
    data[64] = 'o';
    data[31] = 64;
    try bad(error.InvalidEncoding, ERC1155.decodeURIEvent(&topics, &data));
    data[31] = 32;
    data[63] = 33;
    try bad(error.InvalidEncoding, ERC1155.decodeURIEvent(&topics, &data));
}

test "dynamic calldata has exact offsets, byte lengths and no stale padding" {
    var buf: [1024]u8 = undefined;
    var payload: [257]u8 = undefined;
    for (&payload, 0..) |*b, i| b.* = @truncate(i + 1);
    for (0..payload.len + 1) |n| {
        const padded = (n + 31) / 32 * 32;
        const length = 4 + 5 * 32 + 32 + padded;
        @memset(&buf, 0xa7);
        const single = try ERC1155.encodeSafeTransferFrom(&buf, addr(1), addr(2), 3, 4, payload[0..n]);
        try eq(length, single.len);
        try same(u8, "\xf2\x42\x43\x2a", single[0..4]);
        try same(u8, &word(160), single[132..164]);
        try same(u8, &word(n), single[164..196]);
        try same(u8, payload[0..n], single[196..][0..n]);
        try expect(std.mem.allEqual(u8, single[196 + n ..], 0));
        try eq(@as(u8, 0xa7), buf[length]);
        try bad(error.BufferTooSmall, ERC1155.encodeSafeTransferFrom(buf[0 .. length - 1], addr(1), addr(2), 3, 4, payload[0..n]));
    }
}

test "ERC1155 generated batch calls preserve every pair and byte tail" {
    var buf: [1024]u8 = undefined;
    const ids = [_]u256{ 0, 1, 2, 3, ref_value, 5, 6, std.math.maxInt(u256) };
    const amounts = [_]u256{ 1, 0, 0, 12, 321, 8, 90, 99 };
    const payload: [127]u8 = @splat(0xbc);
    for (0..ids.len + 1) |count| {
        const span = (1 + count) * 32;
        for (0..payload.len + 1) |n| {
            const encoded = try ERC1155.encodeSafeBatchTransferFrom(&buf, addr(1), addr(2), ids[0..count], amounts[0..count], payload[0..n]);
            try same(u8, "\x2e\xb2\xc2\xd6", encoded[0..4]);
            const args = encoded[4..];
            try same(u8, &word(160), args[64..96]);
            try same(u8, &word(160 + span), args[96..128]);
            try same(u8, &word(160 + 2 * span), args[128..160]);
            try same(u8, &word(count), args[160..192]);
            try same(u8, &word(count), args[160 + span ..][0..32]);
            for (0..count) |i| {
                try same(u8, &word(ids[i]), args[192 + 32 * i ..][0..32]);
                try same(u8, &word(amounts[i]), args[192 + span + 32 * i ..][0..32]);
            }
            const tail = args[160 + 2 * span ..];
            try same(u8, &word(n), tail[0..32]);
            try same(u8, payload[0..n], tail[32..][0..n]);
            try expect(std.mem.allEqual(u8, tail[32 + n ..], 0));
            try eq(@as(usize, 32 * (1 + (n + 31) / 32)), tail.len);
        }
    }
}

test "ERC1155 uri left-pads uint256 ids and borrows multiword strings" {
    var out: [36]u8 = undefined;
    const call = try ERC1155.encodeURI(&out, 9);
    try same(u8, "\x0e\x89\x34\x1c", call[0..4]);
    try same(u8, &word(9), call[4..]);
    const bytes = "ipfs://voltaire.example/metadata/{id}.json";
    var data: [128]u8 = @splat(0);
    data[31] = 32;
    data[63] = bytes.len;
    @memcpy(data[64..][0..bytes.len], bytes);
    const uri = try ERC1155.decodeURIResult(&data);
    try same(u8, bytes, uri);
    try expect(uri.ptr == data[64..].ptr);
    try same(u8, "", try ERC721.decodeTokenURIResult(&(word(32) ++ word(0))));
}

test "void transfers and ERC20 boolean transfers require distinct return shapes" {
    inline for (.{ ERC721.decodeSafeTransferFromResult, ERC1155.decodeSafeTransferFromResult, ERC1155.decodeSafeBatchTransferFromResult }) |decode| {
        try decode("");
        try bad(error.InvalidEncoding, decode(&word(1)));
    }
    try bad(error.InvalidEncoding, ERC20.decodeTransferResult(""));
}

test "ERC1155 empty TransferBatch contains two distinct tails" {
    const topics = [_]Word{ topic(ev_batch), addressTopic(addr(1)), addressTopic(addr(2)), addressTopic(addr(3)) };
    const data = word(64) ++ word(96) ++ word(0) ++ word(0);
    const result = try ERC1155.decodeTransferBatchEvent(&topics, &data);
    try eq(@as(usize, 0), result.ids.len());
    try eq(@as(usize, 0), result.values.len());
}
