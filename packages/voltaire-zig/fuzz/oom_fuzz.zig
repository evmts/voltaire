//! Exhaustive OOM sweeps over Voltaire's allocation-heavy production entry
//! points.
//!
//! Each test drives one subsystem over several structured inputs through
//! `gen.sweep`: one counting run learns the allocation count N, then N runs
//! fail allocation 0..N-1 on a `FailingAllocator` backed by
//! `std.testing.allocator`. Every induced failure must return
//! `error.OutOfMemory` (or the function's documented mapping of it), free
//! everything it allocated, and never double free or crash. Non-OOM error
//! paths (malformed inputs) are swept too, so partial-allocation cleanup on
//! rejection is covered.
//!
//! Run: `zig build fuzz-oom` (also part of `zig build fuzz`).

const std = @import("std");
const primitives = @import("primitives");
const crypto = @import("crypto");
const precompiles = @import("precompiles");
const gen = @import("gen.zig");
const curves = @import("curves.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Rlp = primitives.Rlp;
const Abi = primitives.AbiEncoding;
const AbiValue = Abi.AbiValue;
const Address = primitives.Address;
const Hex = primitives.Hex;
const Ssz = primitives.Ssz;
const Tx = primitives.Transaction;
const AccessList = primitives.AccessList;
const Authorization = primitives.Authorization;
const Trie = primitives.Trie;
const Eip712 = crypto.Eip712;
const Crypto = crypto.Crypto;

/// Total induced-failure points swept by all tests in this binary.
var total_points: usize = 0;

fn report(name: []const u8, points: usize) void {
    total_points += points;
    std.debug.print("[oom] target={s} points={d} total={d}\n", .{ name, points, total_points });
}

fn fixedAddress(byte: u8) Address {
    return .{ .bytes = @splat(byte) };
}

/// Propagate OOM, accept any other rejection.
fn onlyOom(err: anyerror) anyerror!void {
    if (err == error.OutOfMemory) return err;
}

// ============================================================================
// RLP
// ============================================================================

fn rlpEncodeOps(a: Allocator) !void {
    const items = [_][]const u8{ "", "\x01", "\x80", "dog", &@as([56]u8, @splat('x')), &@as([300]u8, @splat('y')) };
    const list = try Rlp.encode(a, &items);
    defer a.free(list);
    const nested = [_][]const []const u8{ items[0..2], items[2..], &.{} };
    const nested_enc = try Rlp.encodeList(a, &nested);
    defer a.free(nested_enc);
    for ([_]u256{ 0, 1, 0x7f, 0x80, 0xffff, std.math.maxInt(u256) }) |v| {
        const enc = try Rlp.encode(a, v);
        defer a.free(enc);
        const len = try Rlp.getEncodedLength(a, v);
        try testing.expectEqual(enc.len, len);
    }
    for (items) |s| {
        const enc = try Rlp.encodeBytes(a, s);
        defer a.free(enc);
        const oracle = try gen.rlpEncodeData(testing.allocator, .{ .String = s });
        defer testing.allocator.free(oracle);
        try testing.expectEqualSlices(u8, oracle, enc);
    }
    const len_enc = try Rlp.encodeLength(a, 0x01_0000_0000);
    defer a.free(len_enc);
    const cat = try Rlp.concatBytes(a, &items);
    defer a.free(cat);
}

fn rlpDecodeOps(a: Allocator, input: []const u8, valid: bool) !void {
    const decoded = Rlp.decode(a, input, false) catch |err| {
        try onlyOom(err);
        try testing.expect(!valid);
        return;
    };
    defer decoded.data.deinit(a);
    try testing.expect(valid);
    const flat = try Rlp.flatten(a, decoded.data);
    defer a.free(flat);
    const re = try gen.rlpEncodeData(a, decoded.data);
    defer a.free(re);
    try testing.expectEqualSlices(u8, input, re);
    const streamed = try Rlp.decode(a, input, true);
    streamed.data.deinit(a);
}

test "oom: RLP encode/encodeList/encodeBytes/encodeLength" {
    report("rlp.encode", try gen.sweep(testing.allocator, rlpEncodeOps, .{}));
}

test "oom: RLP decode/flatten over generated and malformed inputs" {
    var prng = std.Random.DefaultPrng.init(0x5eed_0001);
    var points: usize = 0;
    for (0..12) |_| {
        const enc = try gen.genRlp(testing.allocator, prng.random(), 0, 4);
        defer testing.allocator.free(enc);
        points += try gen.sweep(testing.allocator, rlpDecodeOps, .{ enc, true });
    }
    // Lists whose later items are malformed: earlier items are allocated
    // before the rejection and must be freed on the error path.
    const malformed = [_][]const u8{
        "\xc8\x83cat\x83dog", // valid control
        "\xc9\x83cat\x83dog\x81", // truncated tail item
        "\xc8\x83cat\x81\x05\x80", // non-canonical single byte in tail
        "\xc6\xc5\x83cat\xb8", // nested truncated long string
        "\xf8\x3a\x83cat" ++ "\xb8\x35" ++ @as([53]u8, @splat('z')), // long list, non-canonical long string
        "\xc2\x80\x80\x00", // trailing remainder
    };
    for (malformed, 0..) |m, i| points += try gen.sweep(testing.allocator, rlpDecodeOps, .{ m, i == 0 });
    var deep_buf: [64]u8 = undefined;
    points += try gen.sweep(testing.allocator, rlpDecodeOps, .{ gen.nestedRlp(&deep_buf, 31), true });
    points += try gen.sweep(testing.allocator, rlpDecodeOps, .{ gen.nestedRlp(&deep_buf, 32), false });
    report("rlp.decode+flatten", points);
}

// ============================================================================
// ABI
// ============================================================================

fn abiOps(a: Allocator, values: []const AbiValue) !void {
    const encoded = try Abi.encodeAbiParameters(a, values);
    defer a.free(encoded);
    var types: [16]Abi.AbiType = undefined;
    for (values, 0..) |v, i| types[i] = v.get_type();
    const decoded = try Abi.decodeAbiParameters(a, encoded, types[0..values.len]);
    defer Abi.freeAbiValues(a, decoded);
    for (values, decoded) |x, y| try testing.expect(gen.abiEql(x, y));

    const selector = Abi.computeSelector("f(uint256)");
    const call = try Abi.encodeFunctionData(a, selector, values);
    defer a.free(call);
    const fd = try Abi.decodeFunctionData(a, call, types[0..values.len]);
    defer Abi.freeAbiValues(a, fd.parameters);
    try testing.expectEqual(selector, fd.selector);

    const packed_bytes = try Abi.encodePacked(a, values);
    defer a.free(packed_bytes);
    if (Abi.encodePackedStrict(a, values)) |strict| {
        a.free(strict);
    } else |err| try onlyOom(err);

    const topics = try Abi.encodeEventTopics(a, "E(uint256)", values);
    defer {
        for (topics) |t| a.free(t);
        a.free(topics);
    }
    try testing.expectEqual(values.len + 1, topics.len);
    const sig = try Abi.createFunctionSignature(a, "f", types[0..values.len]);
    defer a.free(sig);
}

fn abiDecodeOnly(a: Allocator, data: []const u8, types: []const Abi.AbiType) !void {
    const decoded = Abi.decodeAbiParameters(a, data, types) catch |err| return onlyOom(err);
    Abi.freeAbiValues(a, decoded);
}

test "oom: ABI encode/decode/function data/packed/topics over every type" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var prng = std.Random.DefaultPrng.init(0x5eed_0002);
    const rng = prng.random();
    var points: usize = 0;
    // One value of every type, then random mixed tuples.
    for (gen.abi_types) |t| {
        const v = [_]AbiValue{try gen.genAbiValue(arena, rng, t)};
        points += try gen.sweep(testing.allocator, abiOps, .{@as([]const AbiValue, &v)});
    }
    for (0..10) |_| {
        var vals: [6]AbiValue = undefined;
        const n = 2 + rng.uintLessThan(usize, 5);
        for (vals[0..n]) |*v| v.* = try gen.genAbiValue(arena, rng, gen.abi_types[rng.uintLessThan(usize, gen.abi_types.len)]);
        points += try gen.sweep(testing.allocator, abiOps, .{@as([]const AbiValue, vals[0..n])});
    }
    // Malformed: string[] whose last element runs past the data, so earlier
    // elements are decoded and must be freed on rejection.
    const strs = [_][]const u8{ "alpha", "beta", "gamma" };
    const good = try Abi.encodeAbiParameters(testing.allocator, &.{.{ .@"string[]" = &strs }});
    defer testing.allocator.free(good);
    const types = [_]Abi.AbiType{.@"string[]"};
    for ([_]usize{ 32, 64, good.len - 32, good.len - 1 }) |cut| {
        points += try gen.sweep(testing.allocator, abiDecodeOnly, .{ good[0..cut], @as([]const Abi.AbiType, &types) });
    }
    const nested_types = [_]Abi.AbiType{ .@"uint256[][]", .string, .@"bytes32[]" };
    const nested = try Abi.encodeAbiParameters(testing.allocator, &.{
        .{ .@"uint256[][]" = &.{ &.{ 1, 2 }, &.{}, &.{3} } },
        .{ .string = "tail" },
        .{ .@"bytes32[]" = &.{@as([32]u8, @splat(7))} },
    });
    defer testing.allocator.free(nested);
    for ([_]usize{ nested.len, nested.len - 32, nested.len - 64 }) |cut| {
        points += try gen.sweep(testing.allocator, abiDecodeOnly, .{ nested[0..cut], @as([]const Abi.AbiType, &nested_types) });
    }
    report("abi", points);
}

// ============================================================================
// SSZ
// ============================================================================

const SszFixed = struct { a: u8, b: u16, c: u32, d: u64, e: u256, f: bool, g: [4]u8 };

fn sszOps(a: Allocator, data: []const u8) !void {
    const vec = try Ssz.encodeVector(a, u64, &.{ 1, 2, 3 });
    defer a.free(vec);
    const list = try Ssz.encodeList(a, u32, &.{ 7, 8 }, 16);
    defer a.free(list);
    try testing.expectEqual(@as(u32, 2), try Ssz.decodeUint32(list[0..4]));
    const bits = [_]bool{ true, false, true, true, false, false, true, false, true };
    const bv = try Ssz.encodeBitvector(a, &bits);
    defer a.free(bv);
    const bl = try Ssz.encodeBitlist(a, &bits, 64);
    defer a.free(bl);
    const bytes = try Ssz.encodeBytes(a, data);
    defer a.free(bytes);
    const cont = try Ssz.encodeContainer(a, SszFixed, .{ .a = 1, .b = 2, .c = 3, .d = 4, .e = 5, .f = true, .g = .{ 1, 2, 3, 4 } });
    defer a.free(cont);
    const root = try Ssz.hashTreeRoot(a, data);
    const root2 = try Ssz.hashTreeRoot(testing.allocator, data);
    try testing.expectEqual(root2, root);

    var leaves: [5][32]u8 = undefined;
    for (&leaves, 0..) |*l, i| l.* = @splat(@intCast(i));
    const tree = try Ssz.MerkleTree.from(a, &leaves);
    defer tree.deinit(a);
    for (0..leaves.len) |i| {
        const proof = try tree.getProof(a, i);
        defer proof.deinit(a);
        try testing.expect(try Ssz.MerkleTree.verify(proof, tree.getRoot()));
    }
}

test "oom: SSZ encode vector/list/bitlist/container + hashTreeRoot + MerkleTree proofs" {
    var points: usize = 0;
    for ([_]usize{ 0, 1, 32, 33, 64, 65, 200, 1024 }) |len| {
        const data = try testing.allocator.alloc(u8, len);
        defer testing.allocator.free(data);
        for (data, 0..) |*b, i| b.* = @truncate(i *% 31);
        points += try gen.sweep(testing.allocator, sszOps, .{@as([]const u8, data)});
    }
    report("ssz", points);
}

// ============================================================================
// Hex
// ============================================================================

fn hexOps(a: Allocator, bytes: []const u8) !void {
    const h = try Hex.bytesToHex(a, bytes);
    defer a.free(h);
    const back = try Hex.hexToBytes(a, h);
    defer a.free(back);
    try testing.expectEqualSlices(u8, bytes, back);
    const s = try Hex.hexToString(a, h);
    defer a.free(s);
    const sh = try Hex.stringToHex(a, s);
    defer a.free(sh);
    const cat = try Hex.concat(a, &.{ bytes, bytes });
    defer a.free(cat);
    const pl = try Hex.padLeft(a, bytes, 40);
    defer a.free(pl);
    const pr = try Hex.padRight(a, bytes, 40);
    defer a.free(pr);
    if (bytes.len > 0) {
        const x = try Hex.xor(a, h, h);
        defer a.free(x);
    }
    const u = try Hex.u256ToHex(a, @as(u256, std.math.maxInt(u256)) >> @intCast(bytes.len % 200));
    defer a.free(u);
    const u64h = try Hex.u64ToHex(a, bytes.len);
    defer a.free(u64h);
    const z = try Hex.zero(a, bytes.len);
    defer a.free(z);
    const c = try Hex.clone(a, h);
    defer a.free(c);
    const fb = try Hex.fromBoolean(a, bytes.len % 2 == 0);
    defer a.free(fb);
    // Rejected input after allocating the output buffer.
    if (Hex.hexToBytes(a, "0x00zz")) |bad| {
        a.free(bad);
        return error.TestUnexpectedResult;
    } else |err| try onlyOom(err);
}

test "oom: Hex conversions" {
    var points: usize = 0;
    for ([_][]const u8{ "", "\x00", "\xde\xad\xbe\xef", &@as([33]u8, @splat(0xab)) }) |b| {
        points += try gen.sweep(testing.allocator, hexOps, .{b});
    }
    report("hex", points);
}

// ============================================================================
// Transactions, access lists, authorizations
// ============================================================================

const test_key: Crypto.PrivateKey = @splat(0x42);

fn txOps(a: Allocator, data: []const u8, keys_per_item: usize) !void {
    const keys = [_][32]u8{ @splat(1), @splat(2), @splat(3) };
    const items = [_]Tx.AccessListItem{
        .{ .address = fixedAddress(0xaa), .storage_keys = keys[0..keys_per_item] },
        .{ .address = fixedAddress(0xbb), .storage_keys = &.{} },
    };
    const legacy = Tx.LegacyTransaction{ .nonce = 7, .gas_price = 20_000_000_000, .gas_limit = 21000, .to = fixedAddress(0x11), .value = 1_000_000, .data = data, .v = 37, .r = @splat(0x01), .s = @splat(0x02) };
    for ([_]?Address{ legacy.to, null }) |to| {
        var tx = legacy;
        tx.to = to;
        const s = try Tx.encodeLegacyForSigning(a, tx, 1);
        a.free(s);
        const p = try Tx.encodeLegacyForSigningPreEip155(a, tx);
        a.free(p);
        const w = try Tx.encodeLegacySigned(a, tx);
        a.free(w);
        _ = try Tx.computeLegacyTransactionHash(a, tx);
    }
    const signed = try Tx.signLegacyTransaction(a, legacy, test_key, 1);
    try testing.expect(Tx.isLegacyTransactionSigned(signed));

    for ([_]u8{ 0, 1 }) |parity| {
        const sig: [32]u8 = if (parity == 0) @splat(0) else @splat(9);
        const t2930 = Tx.Eip2930Transaction{ .chain_id = 1, .nonce = 1, .gas_price = 1, .gas_limit = 50_000, .to = null, .value = 0, .data = data, .access_list = &items, .y_parity = parity, .r = sig, .s = sig };
        a.free(try Tx.encodeEip2930ForSigning(a, t2930));
        const t1559 = Tx.Eip1559Transaction{ .chain_id = 1, .nonce = 2, .max_priority_fee_per_gas = 1, .max_fee_per_gas = 2, .gas_limit = 50_000, .to = fixedAddress(0x22), .value = 3, .data = data, .access_list = &items, .y_parity = parity, .r = sig, .s = sig };
        a.free(try Tx.encodeEip1559ForSigning(a, t1559));
        _ = try Tx.computeEip1559TransactionHash(a, t1559);
        const hashes = [_]primitives.Blob.VersionedHash{ .{ .bytes = @splat(0x01) }, .{ .bytes = @splat(0x02) } };
        const t4844 = Tx.Eip4844Transaction{ .chain_id = 1, .nonce = 3, .max_priority_fee_per_gas = 1, .max_fee_per_gas = 2, .gas_limit = 50_000, .to = fixedAddress(0x33), .value = 0, .data = data, .access_list = &items, .max_fee_per_blob_gas = 4, .blob_versioned_hashes = &hashes, .y_parity = parity, .r = sig, .s = sig };
        a.free(try Tx.encodeEip4844ForSigning(a, t4844));
        _ = try Tx.computeEip4844TransactionHash(a, t4844);
        const auths = [_]Authorization.Authorization{.{ .chain_id = 1, .address = fixedAddress(0x44), .nonce = 0, .v = 1, .r = @splat(5), .s = @splat(6) }};
        const t7702 = Tx.Eip7702Transaction{ .chain_id = 1, .nonce = 4, .max_priority_fee_per_gas = 1, .max_fee_per_gas = 2, .gas_limit = 80_000, .to = fixedAddress(0x55), .value = 0, .data = data, .access_list = &items, .authorization_list = &auths, .y_parity = parity, .r = sig, .s = sig };
        a.free(try Tx.encodeEip7702ForSigning(a, t7702));
        _ = try Tx.computeEip7702TransactionHash(a, t7702);
    }
    a.free(try Tx.encodeAccessList(a, &items));
}

test "oom: transaction encode (legacy/2930/1559/4844/7702), signing hash, signing" {
    var points: usize = 0;
    for ([_][]const u8{ "", "\x01\x02", &@as([60]u8, @splat(0xcd)) }) |data| {
        for ([_]usize{ 0, 1, 3 }) |k| points += try gen.sweep(testing.allocator, txOps, .{ data, k });
    }
    report("transaction", points);
}

fn accessListOps(a: Allocator) !void {
    const AL = AccessList;
    const k = [_][32]u8{ @splat(1), @splat(2), @splat(3) };
    const list = [_]AL.AccessListEntry{
        .{ .address = fixedAddress(1), .storage_keys = k[0..2] },
        .{ .address = fixedAddress(2), .storage_keys = &.{} },
        .{ .address = fixedAddress(1), .storage_keys = k[1..3] },
    };
    const enc = try AL.encodeAccessList(a, &list);
    defer a.free(enc);
    const dec = try AL.decodeAccessList(a, enc);
    defer {
        for (dec) |e| a.free(e.storage_keys);
        a.free(dec);
    }
    try testing.expectEqual(list.len, dec.len);
    const dedup = try AL.deduplicateAccessList(a, &list);
    defer {
        for (dedup) |e| a.free(e.storage_keys);
        a.free(dedup);
    }
    try testing.expectEqual(@as(usize, 2), dedup.len);
    const merged = try AL.mergeAccessLists(a, &.{ list[0..1], list[1..] });
    defer {
        for (merged) |e| a.free(e.storage_keys);
        a.free(merged);
    }
    const with = try AL.withAddress(a, &list, fixedAddress(9));
    a.free(with);
    const with_key = try AL.withStorageKey(a, &list, fixedAddress(2), @splat(4));
    defer {
        for (with_key) |e| a.free(e.storage_keys);
        a.free(with_key);
    }
    // Item list with a bad key length after a good item: earlier keys freed.
    var bad: [4096]u8 = undefined;
    const bad_enc = try badAccessList(&bad);
    if (AL.decodeAccessList(a, bad_enc)) |d| {
        for (d) |e| a.free(e.storage_keys);
        a.free(d);
        return error.TestUnexpectedResult;
    } else |err| try onlyOom(err);

    var mgr = AL.AccessListManager.init(a);
    defer mgr.deinit();
    _ = try mgr.accessAddress(fixedAddress(3));
    _ = try mgr.accessStorageSlot(fixedAddress(3), 77);
    try mgr.preWarmFromAccessList(&list);
    var snap = try mgr.snapshot();
    defer snap.deinit();
    mgr.clear();
    try mgr.restore(snap);
    try testing.expect(mgr.isStorageSlotWarm(fixedAddress(3), 77));
}

/// `[[addr1, [key32]], [addr2, [key31]]]`: the second item's key is 31 bytes.
fn badAccessList(buf: *[4096]u8) ![]const u8 {
    var fba = std.heap.FixedBufferAllocator.init(buf[0..]);
    const a = fba.allocator();
    var w: std.ArrayList(u8) = .empty;
    const full: [32]u8 = @splat(7);
    for ([_]usize{ 32, 31 }) |key_len| {
        const key = try gen.rlpWrap(a, full[0..key_len], 0x80);
        const keys = try gen.rlpWrap(a, key, 0xc0);
        const addr = try gen.rlpWrap(a, &@as([20]u8, @splat(9)), 0x80);
        const both = try std.mem.concat(a, u8, &.{ addr, keys });
        try w.appendSlice(a, try gen.rlpWrap(a, both, 0xc0));
    }
    return gen.rlpWrap(a, w.items, 0xc0);
}

test "oom: AccessList encode/decode/dedup/merge/with* + AccessListManager snapshot/restore" {
    report("access_list", try gen.sweep(testing.allocator, accessListOps, .{}));
}

fn authorizationOps(a: Allocator) !void {
    var list: [3]Authorization.Authorization = undefined;
    for (&list, 0..) |*auth, i| {
        auth.* = try Authorization.createAuthorization(a, i, fixedAddress(@intCast(0x10 + i)), i, test_key);
    }
    const enc = try Authorization.encodeAuthorizationList(a, &list);
    defer a.free(enc);
    const delegations = try Authorization.processAuthorizations(a, &list);
    defer a.free(delegations);
    const signer = (try Crypto.unaudited_getPublicKey(test_key)).toAddress();
    for (delegations) |d| try testing.expectEqualSlices(u8, &signer.bytes, &d.authority.bytes);
    const text = try Authorization.format(a, &list[0]);
    a.free(text);
}

test "oom: Authorization list encode + processAuthorizations + format" {
    report("authorization", try gen.sweep(testing.allocator, authorizationOps, .{}));
}

// ============================================================================
// Trie
// ============================================================================

fn trieOps(a: Allocator, keys: []const []const u8) !void {
    var trie = Trie.init(a);
    defer trie.deinit();
    for (keys, 0..) |k, i| try trie.put(k, keys[(i + 1) % keys.len]);
    for (keys, 0..) |k, i| {
        const got = (try trie.get(k)) orelse return error.TestUnexpectedResult;
        try testing.expectEqualSlices(u8, keys[(i + 1) % keys.len], got);
    }
    var i: usize = 0;
    while (i < keys.len) : (i += 2) try trie.delete(keys[i]);
    try trie.put(keys[0], "re-inserted");
    _ = trie.root_hash();
    trie.clear();
    try trie.put("after-clear", "v");
}

test "oom: Trie put/get/delete/clear over shared-prefix key sets" {
    var points: usize = 0;
    const sets = [_][]const []const u8{
        &.{ "do", "dog", "doge", "horse" },
        &.{ "\x12\x34", "\x12\x35", "\x12", "\x13\x00\x01", "" },
        &.{ "aaaaaaaa", "aaaaaaab", "aaaabaaa", "b", "aaaaaaaa\x00" },
    };
    for (sets) |s| points += try gen.sweep(testing.allocator, trieOps, .{s});
    report("trie", points);
}

// ============================================================================
// EIP-712
// ============================================================================

fn eip712Ops(a: Allocator, with_arrays: bool) !void {
    var contract: Address = undefined;
    _ = try std.fmt.hexToBytes(&contract.bytes, "CcCCccccCCCCcCCCCCCcCcCccCcCCCcCcccccccC");
    var cow: Address = undefined;
    _ = try std.fmt.hexToBytes(&cow.bytes, "CD2a3d9F938E13CD947Ec05AbC7FE734Df8DD826");
    var bob: Address = undefined;
    _ = try std.fmt.hexToBytes(&bob.bytes, "bBbBBBBbbBBBbbbBbbBbbbbBBbBbbbbBbBbbBBbB");

    var td = Eip712.TypedData.init(a);
    defer td.deinit(a);
    td.domain = try Eip712.create_domain(a, "Ether Mail", "1", 1, contract);
    td.primary_type = try a.dupe(u8, "Mail");
    try td.types.put(a, "Person", &.{ .{ .name = "name", .type = "string" }, .{ .name = "wallet", .type = "address" } });
    if (with_arrays) {
        try td.types.put(a, "Mail", &.{ .{ .name = "from", .type = "Person" }, .{ .name = "to", .type = "Person" }, .{ .name = "contents", .type = "string" }, .{ .name = "tags", .type = "uint256[]" } });
    } else {
        try td.types.put(a, "Mail", &.{ .{ .name = "from", .type = "Person" }, .{ .name = "to", .type = "Person" }, .{ .name = "contents", .type = "string" } });
    }
    try putPerson(a, &td.message, "from", "Cow", cow);
    try putPerson(a, &td.message, "to", "Bob", bob);
    try putString(a, &td.message, "contents", "Hello, Bob!");
    if (with_arrays) {
        const arr = try a.alloc(Eip712.MessageValue, 3);
        for (arr, 0..) |*v, i| v.* = .{ .number = i };
        const key = a.dupe(u8, "tags") catch |err| {
            a.free(arr);
            return err;
        };
        td.message.put(key, .{ .array = arr }) catch |err| {
            a.free(key);
            a.free(arr);
            return err;
        };
    }
    const digest = try Eip712.unaudited_hashTypedData(a, &td);
    if (!with_arrays) {
        var expected: [32]u8 = undefined;
        _ = try std.fmt.hexToBytes(&expected, "be609aee343fb3c4b28e1df9e632fca64fcfaede20f02e86244efddf30957bd2");
        try testing.expectEqualSlices(u8, &expected, &digest);
    }
}

/// Insert `key -> .string` with the caller owning nothing on failure.
fn putString(a: Allocator, map: *std.StringHashMap(Eip712.MessageValue), key: []const u8, value: []const u8) !void {
    const k = try a.dupe(u8, key);
    errdefer a.free(k);
    const v = try a.dupe(u8, value);
    errdefer a.free(v);
    try map.put(k, .{ .string = v });
}

fn putPerson(a: Allocator, map: *std.StringHashMap(Eip712.MessageValue), key: []const u8, name: []const u8, wallet: Address) !void {
    var obj = std.StringHashMap(Eip712.MessageValue).init(a);
    errdefer {
        var owned: Eip712.MessageValue = .{ .object = obj };
        owned.deinit(a);
    }
    try putString(a, &obj, "name", name);
    const wk = try a.dupe(u8, "wallet");
    obj.put(wk, .{ .address = wallet }) catch |err| {
        a.free(wk);
        return err;
    };
    const k = try a.dupe(u8, key);
    errdefer a.free(k);
    try map.put(k, .{ .object = obj });
}

test "oom: EIP-712 typed data build + hashTypedData (spec Mail digest)" {
    var points: usize = 0;
    points += try gen.sweep(testing.allocator, eip712Ops, .{false});
    points += try gen.sweep(testing.allocator, eip712Ops, .{true});
    report("eip712", points);
}

// ============================================================================
// ModExp
// ============================================================================

fn modexpOps(a: Allocator, base: []const u8, exp: []const u8, modulus: []const u8) !void {
    const out = crypto.ModExp.modexp(a, base, exp, modulus) catch |err| return onlyOom(err);
    a.free(out);
    var input: std.ArrayList(u8) = .empty;
    defer input.deinit(testing.allocator);
    for ([_]usize{ base.len, exp.len, modulus.len }) |len| {
        var word: [32]u8 = @splat(0);
        std.mem.writeInt(u256, &word, len, .big);
        try input.appendSlice(testing.allocator, &word);
    }
    try input.appendSlice(testing.allocator, base);
    try input.appendSlice(testing.allocator, exp);
    try input.appendSlice(testing.allocator, modulus);
    for ([_]primitives.Hardfork{ .BYZANTIUM, .BERLIN, .OSAKA }) |fork| {
        const r = precompiles.modexp.execute(a, input.items, 100_000_000, fork) catch |err| {
            try onlyOom(err);
            continue;
        };
        try testing.expectEqual(modulus.len, r.output.len);
        r.deinit(a);
    }
}

test "oom: ModExp big-int path + MODEXP precompile across forks" {
    var points: usize = 0;
    const big_base: [40]u8 = @splat(0xfe);
    const big_mod: [48]u8 = @splat(0xe7);
    const cases = [_][3][]const u8{
        .{ "\x03", "\x0a", "\x0d" },
        .{ &big_base, "\x01\x00\x01", &big_mod },
        .{ &big_base, &big_base, &big_mod },
        .{ &big_base, "\x02", "\x00\x00\x00\x00\x00\x00\x00\x00\x01" },
        .{ "", "", &big_mod },
        .{ &big_base, "\x05", "" },
    };
    for (cases) |c| points += try gen.sweep(testing.allocator, modexpOps, .{ c[0], c[1], c[2] });
    report("modexp", points);
}

// ============================================================================
// Precompiles
// ============================================================================

const Exec = *const fn (Allocator, []const u8, u64) precompiles.PrecompileError!precompiles.PrecompileResult;

fn precompileOps(a: Allocator, exec: Exec, input: []const u8) !void {
    const r = exec(a, input, 50_000_000) catch |err| return onlyOom(err);
    r.deinit(a);
}

fn ecrecoverInput() ![128]u8 {
    const h: [32]u8 = @splat(0x5a);
    const sig = try Crypto.unaudited_signHash(h, test_key);
    var in: [128]u8 = @splat(0);
    @memcpy(in[0..32], &h);
    in[63] = sig.v;
    std.mem.writeInt(u256, in[64..96], sig.r, .big);
    std.mem.writeInt(u256, in[96..128], sig.s, .big);
    return in;
}

test "oom: precompile execute entry points (valid + malformed inputs)" {
    const P = precompiles;
    const ec = try ecrecoverInput();
    var bn_add: [128]u8 = undefined;
    @memcpy(bn_add[0..64], &curves.bn_g1);
    @memcpy(bn_add[64..128], &curves.bn_g1);
    var bn_mul: [96]u8 = @splat(0);
    @memcpy(bn_mul[0..64], &curves.bn_g1);
    bn_mul[95] = 7;
    var bn_pair: [384]u8 = undefined;
    @memcpy(bn_pair[0..64], &curves.bn_g1);
    @memcpy(bn_pair[64..192], &curves.bn_g2);
    @memcpy(bn_pair[192..256], &curves.bn_g1);
    curves.bnNegG1(bn_pair[192..256]);
    @memcpy(bn_pair[256..384], &curves.bn_g2);
    var blake: [213]u8 = @splat(0x11);
    std.mem.writeInt(u32, blake[0..4], 12, .big);
    blake[212] = 1;
    var g1_add: [256]u8 = undefined;
    @memcpy(g1_add[0..128], &curves.bls_g1);
    @memcpy(g1_add[128..256], &curves.bls_g1);
    var g1_mul: [160]u8 = @splat(0);
    @memcpy(g1_mul[0..128], &curves.bls_g1);
    g1_mul[159] = 3;
    var g2_add: [512]u8 = undefined;
    @memcpy(g2_add[0..256], &curves.bls_g2);
    @memcpy(g2_add[256..512], &curves.bls_g2);
    var g2_mul: [288]u8 = @splat(0);
    @memcpy(g2_mul[0..256], &curves.bls_g2);
    g2_mul[287] = 5;
    var bls_pair: [768]u8 = undefined;
    @memcpy(bls_pair[0..128], &curves.bls_g1);
    @memcpy(bls_pair[128..384], &curves.bls_g2);
    @memcpy(bls_pair[384..512], &curves.bls_g1);
    curves.blsNegG1(bls_pair[384..512]);
    @memcpy(bls_pair[512..768], &curves.bls_g2);
    var fp: [64]u8 = @splat(0);
    fp[63] = 9;
    var fp2: [128]u8 = @splat(0);
    fp2[63] = 9;
    fp2[127] = 4;
    const junk: [300]u8 = @splat(0xff);

    const Case = struct { exec: Exec, input: []const u8 };
    const cases = [_]Case{
        .{ .exec = P.ecrecover.execute, .input = &ec },
        .{ .exec = P.ecrecover.execute, .input = junk[0..128] },
        .{ .exec = P.sha256.execute, .input = &junk },
        .{ .exec = P.ripemd160.execute, .input = &junk },
        .{ .exec = P.identity.execute, .input = &junk },
        .{ .exec = P.blake2f.execute, .input = &blake },
        .{ .exec = P.blake2f.execute, .input = junk[0..213] },
        .{ .exec = P.bn254_add.execute, .input = &bn_add },
        .{ .exec = P.bn254_add.execute, .input = junk[0..128] },
        .{ .exec = P.bn254_mul.execute, .input = &bn_mul },
        .{ .exec = P.bn254_pairing.execute, .input = &bn_pair },
        .{ .exec = P.bn254_pairing.execute, .input = junk[0..192] },
        .{ .exec = P.bls12_g1_add.execute, .input = &g1_add },
        .{ .exec = P.bls12_g1_mul.execute, .input = &g1_mul },
        .{ .exec = P.bls12_g1_msm.execute, .input = &g1_mul },
        .{ .exec = P.bls12_g2_add.execute, .input = &g2_add },
        .{ .exec = P.bls12_g2_mul.execute, .input = &g2_mul },
        .{ .exec = P.bls12_g2_msm.execute, .input = &g2_mul },
        .{ .exec = P.bls12_pairing.execute, .input = &bls_pair },
        .{ .exec = P.bls12_map_fp_to_g1.execute, .input = &fp },
        .{ .exec = P.bls12_map_fp2_to_g2.execute, .input = &fp2 },
        .{ .exec = P.bls12_g1_add.execute, .input = junk[0..256] },
        .{ .exec = P.p256verify.execute, .input = junk[0..160] },
        .{ .exec = P.point_evaluation.execute, .input = junk[0..192] },
    };
    var points: usize = 0;
    for (cases) |c| points += try gen.sweep(testing.allocator, precompileOps, .{ c.exec, c.input });
    report("precompiles", points);
}
