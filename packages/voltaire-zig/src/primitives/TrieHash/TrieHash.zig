//! MPT Root Hash Computation
//!
//! Implements the `patricialize()` algorithm from the Ethereum execution-specs
//! (`execution-specs/src/ethereum/forks/frontier/trie.py`). This computes a
//! Merkle Patricia Trie root hash from a flat key-value mapping, exactly
//! matching the spec behavior including node inlining (nodes whose RLP is
//! < 32 bytes are returned as raw RLP structures, not hashed).
//!
//! Uses Voltaire primitives for RLP encoding and keccak256 hashing.
//! Internal node encoding follows the spec's "extended" semantics: small nodes
//! are embedded as nested RLP lists, while large nodes are replaced by their
//! keccak256 hash.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const TrieError = error{
    InvalidNode,
    InvalidKey,
    EmptyInput,
};

const DefaultRlp = @import("../Rlp/Rlp.zig");
const DefaultHash = @import("crypto").Hash;

/// 32-byte hash type (canonical Keccak-256 digest).
pub const Hash32 = @import("../Hash/Hash.zig").Hash;

/// EMPTY_TRIE_ROOT = keccak256(RLP(b"")) = keccak256(0x80)
/// = 0x56e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b421
/// Used when the trie has no entries.
pub const EMPTY_TRIE_ROOT: Hash32 = .{
    0x56, 0xe8, 0x1f, 0x17, 0x1b, 0xcc, 0x55, 0xa6,
    0xff, 0x83, 0x45, 0xe6, 0x92, 0xc0, 0xf8, 0x6e,
    0x5b, 0x48, 0xe0, 0x1b, 0x99, 0x6c, 0xad, 0xc0,
    0x01, 0x62, 0x2f, 0xb5, 0xe3, 0x63, 0xb4, 0x21,
};

/// Compute the MPT root hash of a set of key-value pairs.
///
/// This is the top-level entry point matching the Python spec's `root()`.
/// Keys should already be in their final form (i.e., keccak256'd for secure
/// tries). Values should already be RLP-encoded where needed.
///
/// Algorithm:
/// 1. Convert each key to nibble-list form
/// 2. Call `patricialize()` to build the tree recursively
/// 3. RLP-encode the root node; if < 32 bytes, hash it; otherwise use as-is
pub fn trie_root(
    allocator: Allocator,
    keys: []const []const u8,
    values: []const []const u8,
) !Hash32 {
    return trie_root_with(DefaultRlp, DefaultHash, allocator, keys, values);
}

/// Compute the MPT root hash for a secure trie (keys hashed with keccak256).
///
/// This matches the `secured=True` behavior in the Python execution-specs.
/// Input keys are raw bytes; values should already be RLP-encoded where needed.
pub fn secure_trie_root(
    allocator: Allocator,
    keys: []const []const u8,
    values: []const []const u8,
) !Hash32 {
    return secure_trie_root_with(DefaultRlp, DefaultHash, allocator, keys, values);
}

const STACK_KEY_CAP: usize = 256;
const STACK_RLP_CAP: usize = 640;

/// Compact stack representation of an MPT internal node reference:
/// - Empty: `[0x80]` (`len = 1`, `is_hash = false`)
/// - Inline node (`RLP len < 32`): raw RLP list bytes (`len = 2..31`, `is_hash = false`)
/// - Hashed node (`RLP len >= 32`): `0xa0 || keccak256(RLP)` (`len = 33`, `is_hash = true`)
const EncodedNode = struct {
    buf: [33]u8 = undefined,
    len: u8 = 0,
    is_hash: bool = false,

    const empty: EncodedNode = .{
        .buf = [_]u8{0x80} ++ @as([32]u8, @splat(0)),
        .len = 1,
        .is_hash = false,
    };

    inline fn slice(self: *const EncodedNode) []const u8 {
        return self.buf[0..self.len];
    }

    inline fn fromRawRlp(comptime HashMod: type, rlp: []const u8) EncodedNode {
        var node: EncodedNode = undefined;
        if (rlp.len < 32) {
            @memcpy(node.buf[0..rlp.len], rlp);
            node.len = @intCast(rlp.len);
            node.is_hash = false;
        } else {
            const digest = HashMod.keccak256(rlp);
            node.buf[0] = 0xa0;
            @memcpy(node.buf[1..33], &digest);
            node.len = 33;
            node.is_hash = true;
        }
        return node;
    }
};

fn trie_root_with(
    comptime RlpMod: type,
    comptime HashMod: type,
    allocator: Allocator,
    keys: []const []const u8,
    values: []const []const u8,
) !Hash32 {
    _ = RlpMod;
    return computeRootGeneric(HashMod, []const u8, allocator, keys, values);
}

inline fn hashKeysBatch(comptime HashMod: type, keys: []const []const u8, out: []Hash32) void {
    if (@hasDecl(HashMod, "keccak256x2")) {
        var i: usize = 0;
        while (i + 1 < keys.len) : (i += 2) {
            HashMod.keccak256x2(keys[i], keys[i + 1], &out[i], &out[i + 1]);
        }
        if (i < keys.len) {
            out[i] = HashMod.keccak256(keys[i]);
        }
    } else {
        for (keys, 0..) |key, i| {
            out[i] = HashMod.keccak256(key);
        }
    }
}

fn secure_trie_root_with(
    comptime RlpMod: type,
    comptime HashMod: type,
    allocator: Allocator,
    keys: []const []const u8,
    values: []const []const u8,
) !Hash32 {
    _ = RlpMod;
    if (keys.len != values.len) return TrieError.InvalidKey;
    if (keys.len == 0) return EMPTY_TRIE_ROOT;

    if (keys.len <= STACK_KEY_CAP) {
        var stack_hashes: [STACK_KEY_CAP]Hash32 = undefined;
        hashKeysBatch(HashMod, keys, stack_hashes[0..keys.len]);
        return computeRootGeneric(HashMod, Hash32, allocator, stack_hashes[0..keys.len], values);
    }

    const hashed_keys = try allocator.alloc(Hash32, keys.len);
    defer allocator.free(hashed_keys);
    hashKeysBatch(HashMod, keys, hashed_keys);
    return computeRootGeneric(HashMod, Hash32, allocator, hashed_keys, values);
}

inline fn keyBytes(comptime KeyType: type, keys: []const KeyType, idx: usize) []const u8 {
    if (KeyType == Hash32) return keys[idx][0..];
    return keys[idx];
}

inline fn nibbleAt(key: []const u8, pos: usize) u8 {
    const b = key[pos >> 1];
    return if ((pos & 1) == 0) b >> 4 else b & 0x0f;
}

fn commonNibblePrefixLen(a: []const u8, b: []const u8, level: usize) usize {
    const a_nibs = a.len * 2;
    const b_nibs = b.len * 2;
    const max_nibs = @min(a_nibs, b_nibs);
    if (level >= max_nibs) return 0;

    var pos = level;
    // Align to byte boundary if starting at an odd nibble
    if ((pos & 1) != 0) {
        if ((a[pos >> 1] & 0x0f) != (b[pos >> 1] & 0x0f)) return 0;
        pos += 1;
    }
    // Compare whole bytes directly
    var byte_idx = pos >> 1;
    const max_bytes = max_nibs >> 1;
    while (byte_idx < max_bytes and a[byte_idx] == b[byte_idx]) : (byte_idx += 1) {}
    pos = byte_idx << 1;
    // Check high nibble of first differing byte
    if (pos < max_nibs and (a[byte_idx] >> 4) == (b[byte_idx] >> 4)) {
        pos += 1;
    }
    return pos - level;
}

fn computeRootGeneric(
    comptime HashMod: type,
    comptime KeyType: type,
    allocator: Allocator,
    keys: []const KeyType,
    values: []const []const u8,
) !Hash32 {
    if (keys.len != values.len) return TrieError.InvalidKey;
    if (keys.len == 0) return EMPTY_TRIE_ROOT;

    for (values) |value| {
        if (value.len == 0) return TrieError.EmptyInput;
    }

    var stack_order: [STACK_KEY_CAP]usize = undefined;
    const heap_order: ?[]usize = if (keys.len > STACK_KEY_CAP) try allocator.alloc(usize, keys.len) else null;
    defer if (heap_order) |buf| allocator.free(buf);
    const order: []usize = if (heap_order) |buf| buf else stack_order[0..keys.len];

    for (order, 0..) |*slot, i| slot.* = i;

    const SortCtx = struct {
        keys: []const KeyType,
        pub fn lessThan(ctx: @This(), a: usize, b: usize) bool {
            const ord = std.mem.order(u8, keyBytes(KeyType, ctx.keys, a), keyBytes(KeyType, ctx.keys, b));
            if (ord != .eq) return ord == .lt;
            return a < b; // Preserve insertion order so the last duplicate wins
        }
    };
    std.sort.pdq(usize, order, SortCtx{ .keys = keys }, SortCtx.lessThan);

    // Deduplicate identical keys in-place, keeping the last entry (dict overwrite semantics)
    var unique_len: usize = 0;
    for (0..order.len) |i| {
        if (i + 1 == order.len or
            !std.mem.eql(u8, keyBytes(KeyType, keys, order[i]), keyBytes(KeyType, keys, order[i + 1])))
        {
            order[unique_len] = order[i];
            unique_len += 1;
        }
    }

    const root = try patricializeSorted(HashMod, KeyType, allocator, keys, values, order[0..unique_len], 0);
    if (root.is_hash) {
        return root.buf[1..33].*;
    }
    return HashMod.keccak256(root.slice());
}

fn patricializeSorted(
    comptime HashMod: type,
    comptime KeyType: type,
    allocator: Allocator,
    keys: []const KeyType,
    values: []const []const u8,
    order: []const usize,
    level: usize,
) !EncodedNode {
    if (order.len == 0) return EncodedNode.empty;

    // Single entry -> Leaf node
    if (order.len == 1) {
        const idx = order[0];
        const key = keyBytes(KeyType, keys, idx);
        return encodeLeaf(HashMod, allocator, key, level, key.len * 2 - level, values[idx]);
    }

    // Because `order` is lexicographically sorted, the LCP of all entries is the LCP of first and last.
    const first_key = keyBytes(KeyType, keys, order[0]);
    const last_key = keyBytes(KeyType, keys, order[order.len - 1]);
    const prefix_len = commonNibblePrefixLen(first_key, last_key, level);

    if (prefix_len > 0) {
        const child = try patricializeSorted(HashMod, KeyType, allocator, keys, values, order, level + prefix_len);
        return encodeExtension(HashMod, allocator, first_key, level, prefix_len, &child);
    }

    // Branch node: optional value at `order[0]` (if exact length == level), then up to 16 contiguous ranges.
    var branch_value: []const u8 = &[_]u8{};
    var cur: usize = 0;
    if (first_key.len * 2 == level) {
        branch_value = values[order[0]];
        cur = 1;
    }

    var children: [16]EncodedNode = @splat(.empty);
    while (cur < order.len) {
        const nib = nibbleAt(keyBytes(KeyType, keys, order[cur]), level);
        const start = cur;
        cur += 1;
        while (cur < order.len and nibbleAt(keyBytes(KeyType, keys, order[cur]), level) == nib) : (cur += 1) {}
        children[nib] = try patricializeSorted(HashMod, KeyType, allocator, keys, values, order[start..cur], level + 1);
    }

    return encodeBranch(HashMod, allocator, &children, branch_value);
}

inline fn rlpHeaderLen(len: usize) usize {
    return if (len < 56) 1 else 1 + length_of_length(len);
}

inline fn rlpBytesLen(bytes: []const u8) usize {
    if (bytes.len == 1 and bytes[0] < 0x80) return 1;
    return rlpHeaderLen(bytes.len) + bytes.len;
}

/// Every 1-byte Ethereum HP path has byte value in 0x00..0x3f (< 0x80), so RLP length is 1.
inline fn rlpHpLen(hp_len: usize) usize {
    if (hp_len == 1) return 1;
    return rlpHeaderLen(hp_len) + hp_len;
}

inline fn writeListHeader(payload_len: usize, out: []u8) usize {
    if (payload_len < 56) {
        out[0] = 0xc0 + @as(u8, @intCast(payload_len));
        return 1;
    }
    const ll = length_of_length(payload_len);
    out[0] = 0xf7 + @as(u8, @intCast(ll));
    write_length(payload_len, out[1 .. 1 + ll]);
    return 1 + ll;
}

fn writeHexPathInto(key: []const u8, start_nib: usize, nib_len: usize, is_leaf: bool, out: []u8) usize {
    if (nib_len == 0) {
        out[0] = if (is_leaf) 0x20 else 0x00;
        return 1;
    }
    if ((nib_len & 1) == 1) {
        const prefix: u8 = if (is_leaf) 0x30 else 0x10;
        out[0] = prefix | nibbleAt(key, start_nib);
        const pairs = nib_len >> 1;
        if (((start_nib + 1) & 1) == 0) {
            const byte_start = (start_nib + 1) >> 1;
            @memcpy(out[1 .. 1 + pairs], key[byte_start .. byte_start + pairs]);
        } else {
            for (0..pairs) |i| {
                const p = start_nib + 1 + i * 2;
                out[1 + i] = (nibbleAt(key, p) << 4) | nibbleAt(key, p + 1);
            }
        }
        return 1 + pairs;
    } else {
        out[0] = if (is_leaf) 0x20 else 0x00;
        const pairs = nib_len >> 1;
        if ((start_nib & 1) == 0) {
            const byte_start = start_nib >> 1;
            @memcpy(out[1 .. 1 + pairs], key[byte_start .. byte_start + pairs]);
        } else {
            for (0..pairs) |i| {
                const p = start_nib + i * 2;
                out[1 + i] = (nibbleAt(key, p) << 4) | nibbleAt(key, p + 1);
            }
        }
        return 1 + pairs;
    }
}

fn writeHpRlpInto(key: []const u8, start_nib: usize, nib_len: usize, is_leaf: bool, hp_len: usize, out: []u8) usize {
    if (hp_len == 1) {
        return writeHexPathInto(key, start_nib, nib_len, is_leaf, out);
    }
    var off: usize = undefined;
    if (hp_len < 56) {
        out[0] = 0x80 + @as(u8, @intCast(hp_len));
        off = 1;
    } else {
        const ll = length_of_length(hp_len);
        out[0] = 0xb7 + @as(u8, @intCast(ll));
        write_length(hp_len, out[1 .. 1 + ll]);
        off = 1 + ll;
    }
    const written = writeHexPathInto(key, start_nib, nib_len, is_leaf, out[off..]);
    std.debug.assert(written == hp_len);
    return off + written;
}

fn encodeLeaf(
    comptime HashMod: type,
    allocator: Allocator,
    key: []const u8,
    start_nib: usize,
    nib_len: usize,
    value: []const u8,
) !EncodedNode {
    const hp_len = (nib_len >> 1) + 1;
    const payload_len = rlpHpLen(hp_len) + rlpBytesLen(value);
    const total_len = rlpHeaderLen(payload_len) + payload_len;

    var stack_buf: [STACK_RLP_CAP]u8 = undefined;
    const heap_buf: ?[]u8 = if (total_len > STACK_RLP_CAP) try allocator.alloc(u8, total_len) else null;
    defer if (heap_buf) |b| allocator.free(b);
    const buf = if (heap_buf) |b| b else stack_buf[0..total_len];

    var off = writeListHeader(payload_len, buf);
    off += writeHpRlpInto(key, start_nib, nib_len, true, hp_len, buf[off..]);
    off += encode_bytes_into(value, buf[off..]);
    std.debug.assert(off == total_len);
    return EncodedNode.fromRawRlp(HashMod, buf);
}

fn encodeExtension(
    comptime HashMod: type,
    allocator: Allocator,
    key: []const u8,
    start_nib: usize,
    nib_len: usize,
    child: *const EncodedNode,
) !EncodedNode {
    const hp_len = (nib_len >> 1) + 1;
    const child_slice = child.slice();
    const payload_len = rlpHpLen(hp_len) + child_slice.len;
    const total_len = rlpHeaderLen(payload_len) + payload_len;

    var stack_buf: [STACK_RLP_CAP]u8 = undefined;
    const heap_buf: ?[]u8 = if (total_len > STACK_RLP_CAP) try allocator.alloc(u8, total_len) else null;
    defer if (heap_buf) |b| allocator.free(b);
    const buf = if (heap_buf) |b| b else stack_buf[0..total_len];

    var off = writeListHeader(payload_len, buf);
    off += writeHpRlpInto(key, start_nib, nib_len, false, hp_len, buf[off..]);
    @memcpy(buf[off .. off + child_slice.len], child_slice);
    off += child_slice.len;
    std.debug.assert(off == total_len);
    return EncodedNode.fromRawRlp(HashMod, buf);
}

fn encodeBranch(
    comptime HashMod: type,
    allocator: Allocator,
    children: *const [16]EncodedNode,
    branch_value: []const u8,
) !EncodedNode {
    var payload_len: usize = rlpBytesLen(branch_value);
    for (children) |*child| {
        payload_len += child.len;
    }
    const total_len = rlpHeaderLen(payload_len) + payload_len;

    var stack_buf: [STACK_RLP_CAP]u8 = undefined;
    const heap_buf: ?[]u8 = if (total_len > STACK_RLP_CAP) try allocator.alloc(u8, total_len) else null;
    defer if (heap_buf) |b| allocator.free(b);
    const buf = if (heap_buf) |b| b else stack_buf[0..total_len];

    var off = writeListHeader(payload_len, buf);
    for (children) |*child| {
        const s = child.slice();
        @memcpy(buf[off .. off + s.len], s);
        off += s.len;
    }
    off += encode_bytes_into(branch_value, buf[off..]);
    std.debug.assert(off == total_len);
    return EncodedNode.fromRawRlp(HashMod, buf);
}

fn encode_bytes_into(bytes: []const u8, out: []u8) usize {
    if (bytes.len == 1 and bytes[0] < 0x80) {
        out[0] = bytes[0];
        return 1;
    }

    if (bytes.len < 56) {
        out[0] = 0x80 + @as(u8, @intCast(bytes.len));
        @memcpy(out[1 .. 1 + bytes.len], bytes);
        return 1 + bytes.len;
    }

    const len_len = length_of_length(bytes.len);
    out[0] = 0xb7 + @as(u8, @intCast(len_len));
    write_length(bytes.len, out[1 .. 1 + len_len]);
    @memcpy(out[1 + len_len .. 1 + len_len + bytes.len], bytes);
    return 1 + len_len + bytes.len;
}

fn length_of_length(value: usize) usize {
    var tmp = value;
    var len: usize = 0;
    while (tmp > 0) : (tmp >>= 8) {
        len += 1;
    }
    return len;
}

fn write_length(value: usize, out: []u8) void {
    var tmp = value;
    var i: usize = out.len;
    while (i > 0) {
        i -= 1;
        out[i] = @as(u8, @intCast(tmp & 0xff));
        tmp >>= 8;
    }
}
// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

const testing = std.testing;
const Hex = @import("../Hex/Hex.zig");

test "EMPTY_TRIE_ROOT matches spec constant" {
    // keccak256(rlp(b'')) = keccak256(0x80) =
    // 56e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b421
    const expected = try Hex.hexToBytesFixed(32, "0x56e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b421");
    try testing.expectEqualSlices(u8, &expected, &EMPTY_TRIE_ROOT);
}

test "trie_root - empty trie returns EMPTY_TRIE_ROOT" {
    const allocator = testing.allocator;
    const root = try trie_root(allocator, &[_][]const u8{}, &[_][]const u8{});
    try testing.expectEqualSlices(u8, &EMPTY_TRIE_ROOT, &root);
}

test "trie_root - rejects mismatched key/value lengths" {
    const allocator = testing.allocator;
    const keys = [_][]const u8{"do"};
    const values = [_][]const u8{ "verb", "extra" };

    try testing.expectError(TrieError.InvalidKey, trie_root(allocator, &keys, &values));
}

test "trie_root - rejects empty value" {
    const allocator = testing.allocator;
    const keys = [_][]const u8{"do"};
    const values = [_][]const u8{""};

    try testing.expectError(TrieError.EmptyInput, trie_root(allocator, &keys, &values));
}

test "trie_root - single entry" {
    const allocator = testing.allocator;

    const keys = [_][]const u8{"do"};
    const values = [_][]const u8{"verb"};
    const root = try trie_root(allocator, &keys, &values);

    // The root should NOT be the empty root
    try testing.expect(!std.mem.eql(u8, &root, &EMPTY_TRIE_ROOT));
}

test "secure_trie_root - hex_encoded_securetrie_test test1" {
    const allocator = testing.allocator;
    const key_hexes = [_][]const u8{
        "0xa94f5374fce5edbc8e2a8697c15331677e6ebf0b",
        "0x095e7baea6a6c7c4c2dfeb977efac326af552d87",
        "0xd2571607e241ecf590ed94b12d87c94babe36db6",
        "0x62c01474f089b07dae603491675dc5b5748f7049",
        "0x2adc25665018aa1fe0e6bc666dac8fc2697ff9ba",
    };

    const value_hexes = [_][]const u8{
        "0xf848018405f446a7a056e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b421a0c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470",
        "0xf8440101a056e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b421a004bccc5d94f4d1f99aab44369a910179931772f2a5c001c3229f57831c102769",
        "0xf8440180a0ba4b47865c55a341a4a78759bb913cd15c3ee8eaf30a62fa8d1c8863113d84e8a0c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470",
        "0xf8448080a056e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b421a0c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470",
        "0xf8478083019a59a056e81f171bcc55a6ff8345e692c0f86e5b48e01b996cadc001622fb5e363b421a0c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470",
    };

    var key_bytes: [key_hexes.len][]u8 = undefined;
    var key_slices: [key_hexes.len][]const u8 = undefined;
    defer for (key_bytes) |bytes| allocator.free(bytes);

    for (key_hexes, 0..) |hex, i| {
        key_bytes[i] = try Hex.hexToBytes(allocator, hex);
        key_slices[i] = key_bytes[i];
    }

    var value_bytes: [value_hexes.len][]u8 = undefined;
    var value_slices: [value_hexes.len][]const u8 = undefined;
    defer for (value_bytes) |bytes| allocator.free(bytes);

    for (value_hexes, 0..) |hex, i| {
        value_bytes[i] = try Hex.hexToBytes(allocator, hex);
        value_slices[i] = value_bytes[i];
    }

    const root = try secure_trie_root(allocator, &key_slices, &value_slices);
    const expected = try Hex.hexToBytesFixed(32, "0x730a444e08ab4b8dee147c9b232fc52d34a223d600031c1e9d25bfc985cbd797");
    try testing.expectEqualSlices(u8, &expected, &root);
}

// ---------------------------------------------------------------------------
// trieanyorder.json spec tests (all 7 vectors)
// ---------------------------------------------------------------------------

test "trieanyorder - singleItem" {
    // A -> aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    const allocator = testing.allocator;
    const keys = [_][]const u8{"A"};
    const values = [_][]const u8{"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"};
    const root = try trie_root(allocator, &keys, &values);
    const expected = try Hex.hexToBytesFixed(32, "0xd23786fb4a010da3ce639d66d5e904a11dbc02746d1ce25029e53290cabf28ab");
    try testing.expectEqualSlices(u8, &expected, &root);
}

test "trieanyorder - dogs" {
    // doe -> reindeer, dog -> puppy, dogglesworth -> cat
    const allocator = testing.allocator;
    const keys = [_][]const u8{ "doe", "dog", "dogglesworth" };
    const values = [_][]const u8{ "reindeer", "puppy", "cat" };
    const root = try trie_root(allocator, &keys, &values);
    const expected = try Hex.hexToBytesFixed(32, "0x8aad789dff2f538bca5d8ea56e8abe10f4c7ba3a5dea95fea4cd6e7c3a1168d3");
    try testing.expectEqualSlices(u8, &expected, &root);
}

test "trieanyorder - puppy" {
    // do -> verb, horse -> stallion, doge -> coin, dog -> puppy
    const allocator = testing.allocator;
    const keys = [_][]const u8{ "do", "horse", "doge", "dog" };
    const values = [_][]const u8{ "verb", "stallion", "coin", "puppy" };
    const root = try trie_root(allocator, &keys, &values);
    const expected = try Hex.hexToBytesFixed(32, "0x5991bb8c6514148a29db676a14ac506cd2cd5775ace63c30a4fe457715e9ac84");
    try testing.expectEqualSlices(u8, &expected, &root);
}

test "trieanyorder - foo" {
    // foo -> bar, food -> bass
    const allocator = testing.allocator;
    const keys = [_][]const u8{ "foo", "food" };
    const values = [_][]const u8{ "bar", "bass" };
    const root = try trie_root(allocator, &keys, &values);
    const expected = try Hex.hexToBytesFixed(32, "0x17beaa1648bafa633cda809c90c04af50fc8aed3cb40d16efbddee6fdf63c4c3");
    try testing.expectEqualSlices(u8, &expected, &root);
}

test "trieanyorder - smallValues" {
    // be -> e, dog -> puppy, bed -> d
    const allocator = testing.allocator;
    const keys = [_][]const u8{ "be", "dog", "bed" };
    const values = [_][]const u8{ "e", "puppy", "d" };
    const root = try trie_root(allocator, &keys, &values);
    const expected = try Hex.hexToBytesFixed(32, "0x3f67c7a47520f79faa29255d2d3c084a7a6df0453116ed7232ff10277a8be68b");
    try testing.expectEqualSlices(u8, &expected, &root);
}

test "trieanyorder - testy" {
    // test -> test, te -> testy
    const allocator = testing.allocator;
    const keys = [_][]const u8{ "test", "te" };
    const values = [_][]const u8{ "test", "testy" };
    const root = try trie_root(allocator, &keys, &values);
    const expected = try Hex.hexToBytesFixed(32, "0x8452568af70d8d140f58d941338542f645fcca50094b20f3c3d8c3df49337928");
    try testing.expectEqualSlices(u8, &expected, &root);
}

test "trieanyorder - hex" {
    // 0x0045 -> 0x0123456789, 0x4500 -> 0x9876543210
    // Keys/values are hex-encoded byte strings
    const allocator = testing.allocator;
    const key_left = try Hex.hexToBytesFixed(2, "0x0045");
    const key_right = try Hex.hexToBytesFixed(2, "0x4500");
    const value_left = try Hex.hexToBytesFixed(5, "0x0123456789");
    const value_right = try Hex.hexToBytesFixed(5, "0x9876543210");
    const keys = [_][]const u8{
        key_left[0..],
        key_right[0..],
    };
    const values = [_][]const u8{
        value_left[0..],
        value_right[0..],
    };
    const root = try trie_root(allocator, &keys, &values);
    const expected = try Hex.hexToBytesFixed(32, "0x285505fcabe84badc8aa310e2aae17eddc7d120aabec8a476902c8184b3a3503");
    try testing.expectEqualSlices(u8, &expected, &root);
}

// ---------------------------------------------------------------------------
// trietest.json spec tests (ordered insertion with updates/deletes)
// ---------------------------------------------------------------------------

test "trietest - insert-middle-leaf" {
    // Ordered insertions:
    //   key1aa -> 0123456789012345678901234567890123456789xxx
    //   key1   -> 0123456789012345678901234567890123456789Very_Long
    //   key2bb -> aval3
    //   key2   -> short
    //   key3cc -> aval3
    //   key3   -> 1234567890123456789012345678901
    const allocator = testing.allocator;
    const keys = [_][]const u8{ "key1aa", "key1", "key2bb", "key2", "key3cc", "key3" };
    const values = [_][]const u8{
        "0123456789012345678901234567890123456789xxx",
        "0123456789012345678901234567890123456789Very_Long",
        "aval3",
        "short",
        "aval3",
        "1234567890123456789012345678901",
    };
    const root = try trie_root(allocator, &keys, &values);
    const expected = try Hex.hexToBytesFixed(32, "0xcb65032e2f76c48b82b5c24b3db8f670ce73982869d38cd39a624f23d62a9e89");
    try testing.expectEqualSlices(u8, &expected, &root);
}

test "trietest - branch-value-update" {
    // Ordered insertions where "abc" is set twice (last value wins):
    //   abc  -> 123
    //   abcd -> abcd
    //   abc  -> abc  (overwrites "123")
    // Our trie_root takes final state, so pass the final mapping:
    const allocator = testing.allocator;
    const keys = [_][]const u8{ "abc", "abcd" };
    const values = [_][]const u8{ "abc", "abcd" };
    const root = try trie_root(allocator, &keys, &values);
    const expected = try Hex.hexToBytesFixed(32, "0x7a320748f780ad9ad5b0837302075ce0eeba6c26e3d8562c67ccc0f1b273298a");
    try testing.expectEqualSlices(u8, &expected, &root);
}

/// A direct transcription of the Yellow Paper's trie definition: nibble lists,
/// a scan per level, and one allocation per node. Shares no code with the
/// single-pass encoder.
const ReferenceTrie = struct {
    arena: Allocator,

    const Entry = struct { nibbles: []const u8, value: []const u8 };

    fn string(self: ReferenceTrie, bytes: []const u8) ![]u8 {
        if (bytes.len == 1 and bytes[0] < 0x80) return self.arena.dupe(u8, bytes);
        return self.withHeader(0x80, bytes);
    }

    fn withHeader(self: ReferenceTrie, base: u8, payload: []const u8) ![]u8 {
        var out = std.ArrayList(u8).empty;
        if (payload.len < 56) {
            try out.append(self.arena, base + @as(u8, @intCast(payload.len)));
        } else {
            var size: [8]u8 = undefined;
            std.mem.writeInt(u64, &size, payload.len, .big);
            const digits = std.mem.trimStart(u8, &size, &.{0});
            try out.append(self.arena, base + 55 + @as(u8, @intCast(digits.len)));
            try out.appendSlice(self.arena, digits);
        }
        try out.appendSlice(self.arena, payload);
        return out.items;
    }

    fn path(self: ReferenceTrie, nibbles: []const u8, leaf: bool) ![]u8 {
        var flagged = std.ArrayList(u8).empty;
        const flag: u8 = if (leaf) 2 else 0;
        if (nibbles.len % 2 == 1) {
            try flagged.append(self.arena, flag + 1);
        } else {
            try flagged.appendSlice(self.arena, &.{ flag, 0 });
        }
        try flagged.appendSlice(self.arena, nibbles);
        const out = try self.arena.alloc(u8, flagged.items.len / 2);
        for (out, 0..) |*byte, i| byte.* = flagged.items[2 * i] * 16 + flagged.items[2 * i + 1];
        return self.string(out);
    }

    fn reference(self: ReferenceTrie, rlp: []const u8) ![]const u8 {
        if (rlp.len < 32) return rlp;
        const digest = DefaultHash.keccak256(rlp);
        return self.string(&digest);
    }

    fn node(self: ReferenceTrie, entries: []const Entry) ![]const u8 {
        if (entries.len == 0) return self.string("");
        if (entries.len == 1) {
            const encoded_path = try self.path(entries[0].nibbles, true);
            const value = try self.string(entries[0].value);
            return self.withHeader(0xc0, try std.mem.concat(self.arena, u8, &.{ encoded_path, value }));
        }
        var shared: usize = entries[0].nibbles.len;
        for (entries[1..]) |entry| {
            shared = @min(shared, std.mem.findDiff(u8, entries[0].nibbles, entry.nibbles) orelse shared);
        }
        if (shared > 0) {
            const rest = try self.arena.alloc(Entry, entries.len);
            for (rest, entries) |*out, entry| out.* = .{ .nibbles = entry.nibbles[shared..], .value = entry.value };
            const encoded_path = try self.path(entries[0].nibbles[0..shared], false);
            const child = try self.reference(try self.node(rest));
            return self.withHeader(0xc0, try std.mem.concat(self.arena, u8, &.{ encoded_path, child }));
        }
        var payload = std.ArrayList(u8).empty;
        for (0..16) |nibble| {
            var below = std.ArrayList(Entry).empty;
            for (entries) |entry| {
                if (entry.nibbles.len > 0 and entry.nibbles[0] == nibble)
                    try below.append(self.arena, .{ .nibbles = entry.nibbles[1..], .value = entry.value });
            }
            try payload.appendSlice(self.arena, try self.reference(try self.node(below.items)));
        }
        var own: []const u8 = "";
        for (entries) |entry| {
            if (entry.nibbles.len == 0) own = entry.value;
        }
        try payload.appendSlice(self.arena, try self.string(own));
        return self.withHeader(0xc0, payload.items);
    }

    /// The last value of a repeated key wins, as in a dictionary.
    fn root(self: ReferenceTrie, keys: []const []const u8, values: []const []const u8) !Hash32 {
        var entries = std.ArrayList(Entry).empty;
        for (keys, values, 0..) |key, value, i| {
            const replaced = for (keys[i + 1 ..]) |later| {
                if (std.mem.eql(u8, key, later)) break true;
            } else false;
            if (replaced) continue;
            const nibbles = try self.arena.alloc(u8, key.len * 2);
            for (key, 0..) |byte, j| {
                nibbles[2 * j] = byte / 16;
                nibbles[2 * j + 1] = byte % 16;
            }
            try entries.append(self.arena, .{ .nibbles = nibbles, .value = value });
        }
        return DefaultHash.keccak256(try self.node(entries.items));
    }
};

test "trie_root matches the definition for random keys, prefixes, duplicates, and value sizes" {
    var prng = std.Random.DefaultPrng.init(0x7219_0017);
    const rand = prng.random();
    // Around every size switch: 1-byte strings, 32-byte inlining, 55-byte
    // headers, one- and two-byte lengths, and the encoder's stack buffer.
    const sizes = [_]usize{ 1, 2, 28, 29, 30, 31, 32, 33, 54, 55, 56, 57, 254, 255, 256, 600, 640, 641, 70_000 };
    for (0..400) |round| {
        var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        // 257 and 300 keys leave the stack order buffer.
        const count = switch (round) {
            0 => STACK_KEY_CAP,
            1 => STACK_KEY_CAP + 1,
            2 => 300,
            else => 1 + rand.uintLessThan(usize, 24),
        };
        const keys = try arena.alloc([]const u8, count);
        const values = try arena.alloc([]const u8, count);
        for (keys, values) |*key, *value| {
            // A small alphabet and short keys give shared paths, keys that are
            // prefixes of other keys, duplicates, and the empty key.
            const bytes = try arena.alloc(u8, if (round % 4 == 0) 32 else rand.uintLessThan(usize, 5));
            for (bytes) |*byte| byte.* = if (round % 3 == 0) rand.int(u8) else ([_]u8{ 0x00, 0x01, 0x10, 0x11, 0xff })[rand.uintLessThan(usize, 5)];
            key.* = bytes;
            const size = if (round % 2 == 0) 1 + rand.uintLessThan(usize, 40) else sizes[rand.uintLessThan(usize, sizes.len)];
            const data = try arena.alloc(u8, size);
            rand.bytes(data);
            value.* = data;
        }
        const expected = try (ReferenceTrie{ .arena = arena }).root(keys, values);
        const actual = try trie_root(testing.allocator, keys, values);
        try testing.expectEqualSlices(u8, &expected, &actual);
    }
}
