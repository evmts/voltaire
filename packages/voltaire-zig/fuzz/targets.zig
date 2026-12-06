//! Havoc campaign targets. Each target builds a structure-aware seed (or
//! takes one from the per-thread corpus ring), applies havoc mutations, runs
//! real production entry points under the worker's leak-checked allocator,
//! and checks invariants. A target returns `.ok` when the input was accepted
//! and every invariant held, `.rejected` when production code rejected the
//! input with a documented error, and `error.InvariantViolation` otherwise.

const std = @import("std");
const primitives = @import("primitives");
const crypto = @import("crypto");
const precompiles = @import("precompiles");
const build_options = @import("build_options");
const gen = @import("gen.zig");
const curves = @import("curves.zig");

const Allocator = std.mem.Allocator;
const Rlp = primitives.Rlp;
const Abi = primitives.AbiEncoding;
const AbiValue = Abi.AbiValue;
const Address = primitives.Address;
const Hex = primitives.Hex;
const Ssz = primitives.Ssz;
const Tx = primitives.Transaction;
const AccessList = primitives.AccessList;
const Trie = primitives.Trie;
const Eip712 = crypto.Eip712;
const Crypto = crypto.Crypto;
const Keccak256 = std.crypto.hash.sha3.Keccak256;
const P = precompiles;

pub const MAX_INPUT: usize = 4096;
pub const RING: usize = 8;

pub const Outcome = enum { ok, rejected };

pub const Ring = struct {
    slots: [RING][MAX_INPUT]u8 = undefined,
    lens: [RING]usize = @splat(0),
    count: usize = 0,
};

pub const Ctx = struct {
    gpa: Allocator,
    rng: std.Random,
    buf: *[MAX_INPUT]u8,
    len: usize = 0,
    ring: *Ring,
    target: []const u8 = "",
    seed: u64,
    thread: usize,
    iter: u64 = 0,

    pub fn input(self: *const Ctx) []u8 {
        return self.buf[0..self.len];
    }

    /// Fill `buf` from the ring (1/4) or `seedFn`, then apply havoc with
    /// probability 3/4. Returns the input and whether it was mutated.
    pub fn prepare(self: *Ctx, comptime seedFn: anytype) ![]u8 {
        if (self.ring.count > 0 and self.rng.uintLessThan(u8, 4) == 0) {
            const slot = self.rng.uintLessThan(usize, @min(self.ring.count, RING));
            self.len = self.ring.lens[slot];
            @memcpy(self.buf[0..self.len], self.ring.slots[slot][0..self.len]);
        } else {
            self.len = try seedFn(self);
        }
        if (self.rng.uintLessThan(u8, 4) != 0) self.len = havoc(self.rng, self.buf, self.len, self.ring);
        return self.input();
    }

    pub fn fail(self: *const Ctx, comptime fmt: []const u8, args: anytype) error{InvariantViolation} {
        std.debug.print("\n[INVARIANT] target={s} thread={d} seed={d} iter={d}: " ++ fmt ++ "\n", .{ self.target, self.thread, self.seed, self.iter } ++ args);
        dumpHex(self.input());
        return error.InvariantViolation;
    }

    pub fn check(self: *const Ctx, ok: bool, comptime what: []const u8) error{InvariantViolation}!void {
        if (!ok) return self.fail(what, .{});
    }

    /// Copy `bytes` into the input buffer (truncating) and return its length.
    pub fn put(self: *Ctx, bytes: []const u8) usize {
        const n = @min(bytes.len, MAX_INPUT);
        @memcpy(self.buf[0..n], bytes[0..n]);
        return n;
    }

    pub fn retain(self: *Ctx) void {
        const slot = if (self.ring.count < RING) self.ring.count else self.rng.uintLessThan(usize, RING);
        @memcpy(self.ring.slots[slot][0..self.len], self.input());
        self.ring.lens[slot] = self.len;
        self.ring.count += 1;
    }
};

pub fn dumpHex(bytes: []const u8) void {
    std.debug.print("  input len={d} hex=", .{bytes.len});
    for (bytes[0..@min(bytes.len, 512)]) |b| std.debug.print("{x:0>2}", .{b});
    std.debug.print("{s}\n", .{if (bytes.len > 512) "..." else ""});
}

/// Thread-local pointer to the running context, for the panic handler.
pub threadlocal var current: ?*const Ctx = null;

// ============================================================================
// Havoc mutator
// ============================================================================

const interesting_bytes = [_]u8{ 0x00, 0x01, 0x1b, 0x1c, 0x20, 0x37, 0x38, 0x7f, 0x80, 0x81, 0xb7, 0xb8, 0xbf, 0xc0, 0xf7, 0xf8, 0xfe, 0xff };

fn interestingWord(rng: std.Random, len: usize) u256 {
    const vals = [_]u256{ 0, 1, 0x1f, 0x20, 0x21, 0x40, 0x60, len, len -% 1, len + 1, len + 32, 0xffff_ffff, std.math.maxInt(u64), std.math.maxInt(u64) + 1, 1 << 255, std.math.maxInt(u256) };
    return vals[rng.uintLessThan(usize, vals.len)];
}

/// 1..6 stacked mutations of `buf[0..len]`; returns the new length.
pub fn havoc(rng: std.Random, buf: *[MAX_INPUT]u8, len_in: usize, ring: *const Ring) usize {
    var len = len_in;
    const rounds = rng.uintLessThan(usize, 6) + 1;
    for (0..rounds) |_| {
        if (len == 0) {
            len = rng.uintLessThan(usize, 64) + 1;
            rng.bytes(buf[0..len]);
            continue;
        }
        switch (rng.uintLessThan(u8, 12)) {
            0 => buf[rng.uintLessThan(usize, len)] ^= @as(u8, 1) << rng.int(u3),
            1 => buf[rng.uintLessThan(usize, len)] = interesting_bytes[rng.uintLessThan(usize, interesting_bytes.len)],
            2 => {
                const i = rng.uintLessThan(usize, len);
                const d = rng.uintLessThan(u8, 35) + 1;
                buf[i] = if (rng.boolean()) buf[i] +% d else buf[i] -% d;
            },
            3 => buf[rng.uintLessThan(usize, len)] = rng.int(u8),
            4 => if (len < MAX_INPUT) { // insert random bytes
                const add = @min(MAX_INPUT - len, rng.uintLessThan(usize, 16) + 1);
                const pos = rng.uintLessThan(usize, len + 1);
                std.mem.copyBackwards(u8, buf[pos + add .. len + add], buf[pos..len]);
                rng.bytes(buf[pos .. pos + add]);
                len += add;
            },
            5 => if (len > 1) { // delete a chunk
                const del = rng.uintLessThan(usize, @min(len - 1, 32)) + 1;
                const pos = rng.uintLessThan(usize, len - del + 1);
                std.mem.copyForwards(u8, buf[pos .. len - del], buf[pos + del .. len]);
                len -= del;
            },
            6 => if (len < MAX_INPUT) { // duplicate a chunk at the end
                const chunk = @min(@min(len, MAX_INPUT - len), rng.uintLessThan(usize, 32) + 1);
                const src = rng.uintLessThan(usize, len - chunk + 1);
                @memcpy(buf[len .. len + chunk], buf[src .. src + chunk]);
                len += chunk;
            },
            7 => if (ring.count > 0) { // splice a ring entry tail
                const slot = rng.uintLessThan(usize, @min(ring.count, RING));
                const other = ring.slots[slot][0..ring.lens[slot]];
                if (other.len > 0) {
                    const cut = rng.uintLessThan(usize, len + 1);
                    const from = rng.uintLessThan(usize, other.len);
                    const n = @min(other.len - from, MAX_INPUT - cut);
                    @memcpy(buf[cut .. cut + n], other[from .. from + n]);
                    len = cut + n;
                }
            },
            8 => if (len >= 32) { // 32-byte word boundary value (ABI offsets / lengths)
                const w = rng.uintLessThan(usize, len / 32);
                std.mem.writeInt(u256, buf[w * 32 ..][0..32], interestingWord(rng, len), .big);
            },
            9 => rlpLengthCorrupt(rng, buf[0..len]),
            10 => len = rng.uintLessThan(usize, len + 1), // truncate
            else => { // overwrite a run with 0x00 / 0xff
                const pos = rng.uintLessThan(usize, len);
                const n = @min(len - pos, rng.uintLessThan(usize, 16) + 1);
                @memset(buf[pos .. pos + n], if (rng.boolean()) 0x00 else 0xff);
            },
        }
    }
    return len;
}

/// Find an RLP long-form prefix and corrupt its length bytes with boundary
/// values; otherwise turn a byte into a long-form prefix.
fn rlpLengthCorrupt(rng: std.Random, bytes: []u8) void {
    const start = rng.uintLessThan(usize, bytes.len);
    for (0..bytes.len) |off| {
        const i = (start + off) % bytes.len;
        const p = bytes[i];
        if (!((p >= 0xb8 and p <= 0xbf) or p >= 0xf8)) continue;
        const lol: usize = if (p <= 0xbf) p - 0xb7 else p - 0xf7;
        const end = @min(bytes.len, i + 1 + lol);
        const fill: u8 = switch (rng.uintLessThan(u8, 3)) {
            0 => 0x00,
            1 => 0xff,
            else => rng.int(u8),
        };
        @memset(bytes[i + 1 .. end], fill);
        return;
    }
    bytes[start] = if (rng.boolean()) 0xb8 + rng.uintLessThan(u8, 8) else 0xf8 + rng.uintLessThan(u8, 8);
}

// ============================================================================
// Target table
// ============================================================================

pub const TargetFn = *const fn (*Ctx) anyerror!Outcome;
pub const Target = struct { name: []const u8, weight: u32, run: TargetFn };

pub const targets = [_]Target{
    .{ .name = "rlp_decode", .weight = 12, .run = rlpDecode },
    .{ .name = "rlp_roundtrip", .weight = 6, .run = rlpRoundtrip },
    .{ .name = "abi_decode", .weight = 12, .run = abiDecode },
    .{ .name = "abi_roundtrip", .weight = 6, .run = abiRoundtrip },
    .{ .name = "keccak", .weight = 8, .run = keccak },
    .{ .name = "secp256k1", .weight = 6, .run = secp256k1 },
    .{ .name = "bn254", .weight = 5, .run = bn254 },
    .{ .name = "bls12_381", .weight = 4, .run = bls12381 },
    .{ .name = "ssz", .weight = 8, .run = ssz },
    .{ .name = "hex", .weight = 6, .run = hex },
    .{ .name = "transaction", .weight = 5, .run = transaction },
    .{ .name = "access_list", .weight = 6, .run = accessList },
    .{ .name = "trie", .weight = 4, .run = trie },
    .{ .name = "eip712", .weight = 3, .run = eip712 },
    .{ .name = "modexp", .weight = 5, .run = modexp },
    .{ .name = "hash_precompiles", .weight = 5, .run = hashPrecompiles },
};

fn isOom(err: anyerror) bool {
    return err == error.OutOfMemory;
}

// ============================================================================
// RLP
// ============================================================================

fn seedRlp(ctx: *Ctx) !usize {
    if (ctx.rng.uintLessThan(u8, 8) == 0) {
        var deep: [64]u8 = undefined;
        return ctx.put(gen.nestedRlp(&deep, 28 + ctx.rng.uintLessThan(usize, 8)));
    }
    const enc = try gen.genRlp(ctx.gpa, ctx.rng, 0, 5);
    defer ctx.gpa.free(enc);
    return ctx.put(enc);
}

/// Mutated bytes: decode never crashes or leaks; stream decode, `validate`,
/// and `isCanonical` agree; accepted items re-encode byte-identically through
/// an independent encoder; depth stays below `MAX_RLP_DEPTH`.
fn rlpDecode(ctx: *Ctx) anyerror!Outcome {
    const in = try ctx.prepare(seedRlp);
    const a = ctx.gpa;
    const canonical = Rlp.isCanonical(in);
    const valid = Rlp.validate(a, in);
    const streamed = Rlp.decode(a, in, true) catch |err| {
        if (isOom(err)) return err;
        try ctx.check(!canonical, "isCanonical accepted input that stream decode rejects");
        try ctx.check(!valid, "validate accepted input that decode rejects");
        return .rejected;
    };
    defer streamed.data.deinit(a);
    const consumed = in.len - streamed.remainder.len;
    const re = try gen.rlpEncodeData(a, streamed.data);
    defer a.free(re);
    if (!std.mem.eql(u8, re, in[0..consumed])) return ctx.fail("encode(decode(x)) != x (consumed {d})", .{consumed});
    try ctx.check(canonical, "decode accepted an item isCanonical rejects");

    var strings: usize = 0;
    var depth: u32 = 0;
    gen.rlpShape(streamed.data, 0, &strings, &depth);
    try ctx.check(depth < Rlp.MAX_RLP_DEPTH, "decoded nesting reached MAX_RLP_DEPTH");
    const flat = try Rlp.flatten(a, streamed.data);
    defer a.free(flat);
    try ctx.check(flat.len == strings, "flatten count != string leaves");

    if (streamed.remainder.len == 0) {
        try ctx.check(valid, "validate rejected fully-consumed canonical input");
        return .ok;
    }
    try ctx.check(!valid, "validate accepted trailing bytes");
    if (Rlp.decode(a, in, false)) |d| {
        d.data.deinit(a);
        return ctx.fail("non-stream decode accepted trailing bytes", .{});
    } else |err| {
        if (isOom(err)) return err;
        try ctx.check(err == error.InvalidRemainder, "trailing bytes not reported as InvalidRemainder");
    }
    return .ok;
}

/// Generated trees and integers round-trip through production encode/decode.
fn rlpRoundtrip(ctx: *Ctx) anyerror!Outcome {
    const a = ctx.gpa;
    const enc = try gen.genRlp(a, ctx.rng, 0, 6);
    defer a.free(enc);
    ctx.len = ctx.put(enc);
    const d = try Rlp.decode(a, enc, false);
    defer d.data.deinit(a);
    const re = try gen.rlpEncodeData(a, d.data);
    defer a.free(re);
    try ctx.check(std.mem.eql(u8, re, enc), "generated canonical RLP did not round-trip");

    const v: u256 = switch (ctx.rng.uintLessThan(u8, 3)) {
        0 => ctx.rng.uintLessThan(u256, 0x100),
        1 => ctx.rng.int(u64),
        else => ctx.rng.int(u256),
    };
    const ienc = try Rlp.encode(a, v);
    defer a.free(ienc);
    const idec = try Rlp.decode(a, ienc, false);
    defer idec.data.deinit(a);
    const s = switch (idec.data) {
        .String => |s| s,
        .List => return ctx.fail("integer decoded as list", .{}),
    };
    try ctx.check(s.len <= 32 and (s.len == 0 or s[0] != 0), "integer encoding not minimal");
    var back: u256 = 0;
    for (s) |byte| back = (back << 8) | byte;
    try ctx.check(back == v, "integer did not round-trip");
    return .ok;
}

// ============================================================================
// ABI
// ============================================================================

/// Input layout: [n][type ids x n][abi data...].
fn seedAbi(ctx: *Ctx) !usize {
    var arena_state = std.heap.ArenaAllocator.init(ctx.gpa);
    defer arena_state.deinit();
    const n = 1 + ctx.rng.uintLessThan(usize, 4);
    var vals: [4]AbiValue = undefined;
    ctx.buf[0] = @intCast(n);
    for (0..n) |i| {
        const ti = ctx.rng.uintLessThan(usize, gen.abi_types.len);
        ctx.buf[1 + i] = @intCast(ti);
        vals[i] = try gen.genAbiValue(arena_state.allocator(), ctx.rng, gen.abi_types[ti]);
    }
    const enc = try Abi.encodeAbiParameters(ctx.gpa, vals[0..n]);
    defer ctx.gpa.free(enc);
    const n_data = @min(enc.len, MAX_INPUT - 1 - n);
    @memcpy(ctx.buf[1 + n ..][0..n_data], enc[0..n_data]);
    return 1 + n + n_data;
}

/// Mutated encodings: decode never crashes or leaks; an accepted decode
/// re-encodes to a canonical fixed point (decode(encode(v)) == v,
/// encode is idempotent) whose static head words equal the input's.
fn abiDecode(ctx: *Ctx) anyerror!Outcome {
    const in = try ctx.prepare(seedAbi);
    if (in.len < 2) return .rejected;
    const n = 1 + in[0] % 4;
    if (in.len < 1 + n) return .rejected;
    var types: [4]Abi.AbiType = undefined;
    for (0..n) |i| types[i] = gen.abi_types[in[1 + i] % gen.abi_types.len];
    const data = in[1 + n ..];
    const a = ctx.gpa;
    const decoded = Abi.decodeAbiParameters(a, data, types[0..n]) catch |err| {
        if (isOom(err)) return err;
        return .rejected;
    };
    defer Abi.freeAbiValues(a, decoded);
    const re = try Abi.encodeAbiParameters(a, decoded);
    defer a.free(re);
    const again = try Abi.decodeAbiParameters(a, re, types[0..n]);
    defer Abi.freeAbiValues(a, again);
    for (decoded, again) |x, y| try ctx.check(gen.abiEql(x, y), "decode(encode(decode(x))) != decode(x)");
    const re2 = try Abi.encodeAbiParameters(a, again);
    defer a.free(re2);
    try ctx.check(std.mem.eql(u8, re, re2), "ABI encoding is not a fixed point");
    var off: usize = 0;
    for (types[0..n]) |t| {
        const h = gen.headSize(t);
        if (!t.is_dynamic()) try ctx.check(std.mem.eql(u8, re[off .. off + h], data[off .. off + h]), "static head word changed across decode/encode");
        off += h;
    }
    return .ok;
}

/// Generated values: encode/decode, function data, packed widths and event
/// topics agree with the ABI spec.
fn abiRoundtrip(ctx: *Ctx) anyerror!Outcome {
    const a = ctx.gpa;
    var arena_state = std.heap.ArenaAllocator.init(a);
    defer arena_state.deinit();
    const n = 1 + ctx.rng.uintLessThan(usize, 5);
    var vals: [5]AbiValue = undefined;
    var types: [5]Abi.AbiType = undefined;
    for (0..n) |i| {
        types[i] = gen.abi_types[ctx.rng.uintLessThan(usize, gen.abi_types.len)];
        vals[i] = try gen.genAbiValue(arena_state.allocator(), ctx.rng, types[i]);
    }
    const enc = try Abi.encodeAbiParameters(a, vals[0..n]);
    defer a.free(enc);
    ctx.len = ctx.put(enc);
    const dec = try Abi.decodeAbiParameters(a, enc, types[0..n]);
    defer Abi.freeAbiValues(a, dec);
    for (vals[0..n], dec) |x, y| try ctx.check(gen.abiEql(x, y), "decode(encode(v)) != v");

    var sel: [4]u8 = undefined;
    ctx.rng.bytes(&sel);
    const call = try Abi.encodeFunctionData(a, sel, vals[0..n]);
    defer a.free(call);
    try ctx.check(std.mem.eql(u8, call[0..4], &sel) and std.mem.eql(u8, call[4..], enc), "function data != selector ++ params");

    const pk = try Abi.encodePacked(a, vals[0..n]);
    defer a.free(pk);
    var width: usize = 0;
    var all_elementary = true;
    for (types[0..n]) |t| {
        if (gen.packedWidth(t)) |w| width += w else all_elementary = false;
    }
    if (all_elementary) try ctx.check(pk.len == width, "packed length != sum of natural widths");

    const topics = try Abi.encodeEventTopics(a, "Ev()", vals[0..n]);
    defer {
        for (topics) |t| a.free(t);
        a.free(topics);
    }
    try ctx.check(topics.len == n + 1, "topic count != indexed + 1");
    for (vals[0..n], topics[1..], types[0..n]) |v, topic, t| {
        try ctx.check(topic.len == 32, "topic is not 32 bytes");
        if (gen.packedWidth(t) != null) {
            const word = try Abi.encodeAbiParameters(a, &.{v});
            defer a.free(word);
            try ctx.check(std.mem.eql(u8, word, topic), "elementary topic != ABI word");
        } else if (t == .bytes or t == .string) {
            var h: [32]u8 = undefined;
            Keccak256.hash(if (t == .bytes) v.bytes else v.string, &h, .{});
            try ctx.check(std.mem.eql(u8, &h, topic), "bytes/string topic != keccak(content)");
        }
    }
    return .ok;
}

// ============================================================================
// Keccak
// ============================================================================

fn seedRandom(ctx: *Ctx) !usize {
    const lens = [_]usize{ 0, 1, 31, 32, 33, 135, 136, 137, 271, 272, 1000 };
    const n = if (ctx.rng.boolean()) lens[ctx.rng.uintLessThan(usize, lens.len)] else ctx.rng.uintLessThan(usize, 2048);
    ctx.rng.bytes(ctx.buf[0..n]);
    return n;
}

/// Differential: every production Keccak path (incl. the Rust keccak-asm
/// wrapper when linked) equals `std.crypto.hash.sha3.Keccak256`, and
/// incremental hashing over random splits equals one-shot.
fn keccak(ctx: *Ctx) anyerror!Outcome {
    const in = try ctx.prepare(seedRandom);
    var ref: [32]u8 = undefined;
    Keccak256.hash(in, &ref, .{});
    try ctx.check(std.mem.eql(u8, &ref, &crypto.Hash.keccak256(in)), "Hash.keccak256 != reference");
    var asm_out: [32]u8 = undefined;
    crypto.keccak_asm.keccak256(in, &asm_out) catch return ctx.fail("keccak_asm.keccak256 failed", .{});
    try ctx.check(std.mem.eql(u8, &ref, &asm_out), "keccak_asm.keccak256 != reference");
    var accel: [32]u8 = undefined;
    crypto.Keccak256_Accel.Keccak256_Accel.hash(in, &accel);
    try ctx.check(std.mem.eql(u8, &ref, &accel), "Keccak256_Accel != reference");

    var h = Keccak256.init(.{});
    var pos: usize = 0;
    while (pos < in.len) {
        const step = @min(in.len - pos, ctx.rng.uintLessThan(usize, 200) + 1);
        h.update(in[pos .. pos + step]);
        pos += step;
    }
    var inc: [32]u8 = undefined;
    h.final(&inc);
    try ctx.check(std.mem.eql(u8, &ref, &inc), "incremental != one-shot");

    var inputs = [_][]const u8{ in, in[0 .. in.len / 2], in[in.len / 3 ..] };
    var outs: [3][32]u8 = undefined;
    crypto.keccak_asm.keccak256_batch(&inputs, &outs) catch return ctx.fail("keccak256_batch failed", .{});
    for (inputs, outs) |x, o| {
        var r: [32]u8 = undefined;
        Keccak256.hash(x, &r, .{});
        try ctx.check(std.mem.eql(u8, &r, &o), "keccak256_batch != reference");
    }
    try ctx.check(std.mem.eql(u8, &Abi.computeSelector(in), ref[0..4]), "computeSelector != keccak[0..4]");
    try ctx.check(std.mem.eql(u8, &crypto.Hash.selectorFromSignature(in), ref[0..4]), "selectorFromSignature != keccak[0..4]");
    return .ok;
}

// ============================================================================
// secp256k1
// ============================================================================

fn seedSecp(ctx: *Ctx) !usize {
    ctx.rng.bytes(ctx.buf[0..192]);
    if (ctx.rng.uintLessThan(u8, 16) == 0) @memset(ctx.buf[0..32], 0);
    return 192;
}

fn ecrecoverPrecompile(ctx: *Ctx, hash: [32]u8, v: u8, r: u256, s: u256) !?Address {
    var in: [128]u8 = @splat(0);
    @memcpy(in[0..32], &hash);
    in[63] = v;
    std.mem.writeInt(u256, in[64..96], r, .big);
    std.mem.writeInt(u256, in[96..128], s, .big);
    const res = try P.ecrecover.execute(ctx.gpa, &in, 3000);
    defer res.deinit(ctx.gpa);
    try ctx.check(res.gas_used == 3000, "ecrecover gas != 3000");
    if (res.output.len == 0) return null;
    try ctx.check(res.output.len == 32 and curves.isZero(res.output[0..12]), "ecrecover output not a padded address");
    return .{ .bytes = res.output[12..32].* };
}

/// sign -> recover yields the signer; s is low; the malleated (r, n-s, v^1)
/// is rejected by EIP-2 recovery but accepted by the ECRECOVER precompile
/// with the same signer; out-of-range r/s are rejected; garbage never crashes.
fn secp256k1(ctx: *Ctx) anyerror!Outcome {
    const in = try ctx.prepare(seedSecp);
    if (in.len < 64) return .rejected;
    const key: [32]u8 = in[0..32].*;
    const hash: [32]u8 = in[32..64].*;
    const n = crypto.secp256k1.SECP256K1_N;
    const k = std.mem.readInt(u256, &key, .big);
    const sig = Crypto.unaudited_signHash(hash, key) catch |err| {
        try ctx.check(err == error.InvalidPrivateKey and (k == 0 or k >= n), "signHash failed for a valid key");
        return garbageSignatures(ctx, in[64..]);
    };
    try ctx.check(k != 0 and k < n, "signHash accepted an out-of-range key");
    try ctx.check(sig.s <= n / 2 and (sig.v == 27 or sig.v == 28), "signature not low-s / v not 27|28");
    const signer = (try Crypto.unaudited_getPublicKey(key)).toAddress();
    const rec = try Crypto.unaudited_recoverAddress(hash, sig);
    try ctx.check(std.mem.eql(u8, &rec.bytes, &signer.bytes), "recover(sign(h)) != signer");
    try ctx.check(try Crypto.unaudited_verifySignature(hash, sig, signer), "verifySignature rejected a valid signature");
    const pre = (try ecrecoverPrecompile(ctx, hash, sig.v, sig.r, sig.s)) orelse return ctx.fail("ECRECOVER rejected a valid signature", .{});
    try ctx.check(std.mem.eql(u8, &pre.bytes, &signer.bytes), "ECRECOVER != signer");

    const mal = Crypto.Signature{ .r = sig.r, .s = n - sig.s, .v = if (sig.v == 27) 28 else 27 };
    try ctx.check(std.meta.isError(Crypto.unaudited_recoverAddress(hash, mal)), "EIP-2 recovery accepted high-s");
    const pre_mal = (try ecrecoverPrecompile(ctx, hash, mal.v, mal.r, mal.s)) orelse return ctx.fail("ECRECOVER rejected malleated high-s signature", .{});
    try ctx.check(std.mem.eql(u8, &pre_mal.bytes, &signer.bytes), "ECRECOVER(malleated) != signer");
    for ([_][2]u256{ .{ 0, sig.s }, .{ n, sig.s }, .{ sig.r, 0 }, .{ sig.r, n } }) |rs| {
        try ctx.check(try ecrecoverPrecompile(ctx, hash, sig.v, rs[0], rs[1]) == null, "ECRECOVER accepted r/s out of [1, n-1]");
        try ctx.check(std.meta.isError(Crypto.unaudited_recoverAddress(hash, .{ .r = rs[0], .s = rs[1], .v = sig.v })), "recovery accepted r/s out of range");
    }
    _ = try garbageSignatures(ctx, in[64..]);
    return .ok;
}

fn garbageSignatures(ctx: *Ctx, rest: []const u8) anyerror!Outcome {
    var raw: [128]u8 = @splat(0);
    @memcpy(raw[0..@min(rest.len, 128)], rest[0..@min(rest.len, 128)]);
    const res = try P.ecrecover.execute(ctx.gpa, &raw, 3000);
    defer res.deinit(ctx.gpa);
    try ctx.check(res.output.len == 0 or (res.output.len == 32 and curves.isZero(res.output[0..12])), "ECRECOVER garbage output malformed");
    const g = Crypto.Signature{ .r = std.mem.readInt(u256, raw[64..96], .big), .s = std.mem.readInt(u256, raw[96..128], .big), .v = raw[63] };
    _ = Crypto.unaudited_recoverAddress(raw[0..32].*, g) catch {};
    return .rejected;
}

// ============================================================================
// BN254
// ============================================================================

fn seedCurve(ctx: *Ctx) !usize {
    const n = 16 + ctx.rng.uintLessThan(usize, 400);
    ctx.rng.bytes(ctx.buf[0..n]);
    return n;
}

fn bnMul(ctx: *Ctx, point: [64]u8, k: u256) ![64]u8 {
    var in: [96]u8 = undefined;
    @memcpy(in[0..64], &point);
    std.mem.writeInt(u256, in[64..96], k, .big);
    const r = try P.bn254_mul.execute(ctx.gpa, &in, 1_000_000);
    defer r.deinit(ctx.gpa);
    try ctx.check(r.output.len == 64, "ECMUL output length");
    if (build_options.with_rust) {
        var ark: [64]u8 = undefined;
        crypto.bn254_arkworks.ecmul(&in, &ark) catch return ctx.fail("arkworks ecmul rejected a valid point", .{});
        try ctx.check(std.mem.eql(u8, &ark, r.output), "pure-Zig ECMUL != arkworks");
    }
    return r.output[0..64].*;
}

fn bnAdd(ctx: *Ctx, p: [64]u8, q: [64]u8) ![64]u8 {
    var in: [128]u8 = undefined;
    @memcpy(in[0..64], &p);
    @memcpy(in[64..128], &q);
    const r = try P.bn254_add.execute(ctx.gpa, &in, 1_000_000);
    defer r.deinit(ctx.gpa);
    try ctx.check(r.output.len == 64, "ECADD output length");
    return r.output[0..64].*;
}

/// k·G + m·G == (k+m)·G, A + (-A) == O, r·G == O, pairing
/// e(A, G2)·e(-A, G2) == 1, arkworks agrees; malformed inputs never crash.
fn bn254(ctx: *Ctx) anyerror!Outcome {
    const in = try ctx.prepare(seedCurve);
    if (in.len < 16) return .rejected;
    const k: u256 = std.mem.readInt(u64, in[0..8], .little);
    const m: u256 = std.mem.readInt(u64, in[8..16], .little);
    const A = try bnMul(ctx, curves.bn_g1, k);
    const B = try bnMul(ctx, curves.bn_g1, m);
    try ctx.check(std.mem.eql(u8, &(try bnAdd(ctx, A, B)), &(try bnMul(ctx, curves.bn_g1, k + m))), "kG + mG != (k+m)G");
    var negA = A;
    curves.bnNegG1(&negA);
    try ctx.check(curves.isZero(&(try bnAdd(ctx, A, negA))), "A + (-A) != O");
    try ctx.check(curves.isZero(&(try bnMul(ctx, A, curves.bn_r))), "r*A != O");
    if (ctx.rng.uintLessThan(u8, 16) == 0) try bnPairing(ctx, A, negA);

    const tail = in[16..];
    if (P.bn254_add.execute(ctx.gpa, tail, 1_000_000)) |r| {
        r.deinit(ctx.gpa);
    } else |err| if (err != error.InvalidPoint) return ctx.fail("ECADD garbage: unexpected {s}", .{@errorName(err)});
    if (P.bn254_mul.execute(ctx.gpa, tail, 1_000_000)) |r| {
        defer r.deinit(ctx.gpa);
        if (build_options.with_rust) {
            var padded: [96]u8 = @splat(0);
            @memcpy(padded[0..@min(tail.len, 96)], tail[0..@min(tail.len, 96)]);
            var ark: [64]u8 = undefined;
            if (crypto.bn254_arkworks.ecmul(&padded, &ark)) |_| {
                try ctx.check(std.mem.eql(u8, &ark, r.output), "ECMUL garbage: pure-Zig != arkworks");
            } else |_| {}
        }
    } else |err| if (err != error.InvalidPoint) return ctx.fail("ECMUL garbage: unexpected {s}", .{@errorName(err)});
    const pair_len = tail.len - tail.len % 192;
    if (pair_len > 0 and pair_len <= 384) {
        if (P.bn254_pairing.execute(ctx.gpa, tail[0..pair_len], 10_000_000)) |r| {
            defer r.deinit(ctx.gpa);
            try ctx.check(r.output.len == 32 and curves.isZero(r.output[0..31]) and r.output[31] <= 1, "ECPAIRING output not a bool word");
        } else |err| if (err != error.InvalidPairing) return ctx.fail("ECPAIRING garbage: unexpected {s}", .{@errorName(err)});
    }
    return .ok;
}

fn bnPairing(ctx: *Ctx, A: [64]u8, negA: [64]u8) !void {
    var in: [384]u8 = undefined;
    @memcpy(in[0..64], &A);
    @memcpy(in[64..192], &curves.bn_g2);
    @memcpy(in[192..256], &negA);
    @memcpy(in[256..384], &curves.bn_g2);
    const r = try P.bn254_pairing.execute(ctx.gpa, &in, 10_000_000);
    defer r.deinit(ctx.gpa);
    try ctx.check(r.output[31] == 1, "e(A,G2)*e(-A,G2) != 1");
    if (build_options.with_rust) {
        var ark: [32]u8 = undefined;
        crypto.bn254_arkworks.ecpairing(&in, &ark) catch return ctx.fail("arkworks ecpairing rejected valid input", .{});
        try ctx.check(std.mem.eql(u8, &ark, r.output), "pure-Zig ECPAIRING != arkworks");
    }
}

// ============================================================================
// BLS12-381 (EIP-2537 precompiles over blst)
// ============================================================================

fn blsExec(ctx: *Ctx, exec: anytype, in: []const u8, comptime out_len: usize) ![out_len]u8 {
    const r = exec(ctx.gpa, in, 100_000_000) catch |err| return ctx.fail("BLS precompile rejected valid input: {s}", .{@errorName(err)});
    defer r.deinit(ctx.gpa);
    try ctx.check(r.output.len == out_len, "BLS output length");
    return r.output[0..out_len].*;
}

fn blsMul(ctx: *Ctx, comptime G: usize, exec: anytype, point: [G]u8, k: u256) ![G]u8 {
    var in: [G + 32]u8 = undefined;
    @memcpy(in[0..G], &point);
    std.mem.writeInt(u256, in[G..][0..32], k, .big);
    return blsExec(ctx, exec, &in, G);
}

fn blsAdd(ctx: *Ctx, comptime G: usize, exec: anytype, p: [G]u8, q: [G]u8) ![G]u8 {
    var in: [2 * G]u8 = undefined;
    @memcpy(in[0..G], &p);
    @memcpy(in[G..], &q);
    return blsExec(ctx, exec, &in, G);
}

/// Same group laws on G1 and G2; pairing e(A, G2)·e(-A, G2) == 1;
/// arkworks G1 add agrees when linked; malformed inputs never crash.
fn bls12381(ctx: *Ctx) anyerror!Outcome {
    const in = try ctx.prepare(seedCurve);
    if (in.len < 16) return .rejected;
    const k: u256 = std.mem.readInt(u64, in[0..8], .little);
    const m: u256 = std.mem.readInt(u64, in[8..16], .little);
    const A = try blsMul(ctx, 128, P.bls12_g1_mul.execute, curves.bls_g1, k);
    const B = try blsMul(ctx, 128, P.bls12_g1_mul.execute, curves.bls_g1, m);
    const sum = try blsAdd(ctx, 128, P.bls12_g1_add.execute, A, B);
    try ctx.check(std.mem.eql(u8, &sum, &(try blsMul(ctx, 128, P.bls12_g1_mul.execute, curves.bls_g1, k + m))), "G1: kG + mG != (k+m)G");
    var negA = A;
    curves.blsNegG1(&negA);
    try ctx.check(curves.isZero(&(try blsAdd(ctx, 128, P.bls12_g1_add.execute, A, negA))), "G1: A + (-A) != O");
    if (build_options.with_rust) {
        var ark_in: [256]u8 = undefined;
        @memcpy(ark_in[0..128], &A);
        @memcpy(ark_in[128..], &B);
        var ark: [128]u8 = undefined;
        crypto.bn254_arkworks.bls12381G1Add(&ark_in, &ark) catch return ctx.fail("arkworks BLS G1 add rejected valid points", .{});
        try ctx.check(std.mem.eql(u8, &ark, &sum), "blst G1 add != arkworks");
    }
    if (ctx.rng.uintLessThan(u8, 4) == 0) {
        const C = try blsMul(ctx, 256, P.bls12_g2_mul.execute, curves.bls_g2, k);
        const D = try blsMul(ctx, 256, P.bls12_g2_mul.execute, curves.bls_g2, m);
        const s2 = try blsAdd(ctx, 256, P.bls12_g2_add.execute, C, D);
        try ctx.check(std.mem.eql(u8, &s2, &(try blsMul(ctx, 256, P.bls12_g2_mul.execute, curves.bls_g2, k + m))), "G2: kG + mG != (k+m)G");
        var negC = C;
        curves.blsNegG2(&negC);
        try ctx.check(curves.isZero(&(try blsAdd(ctx, 256, P.bls12_g2_add.execute, C, negC))), "G2: C + (-C) != O");
    }
    if (ctx.rng.uintLessThan(u8, 32) == 0) {
        var pin: [768]u8 = undefined;
        @memcpy(pin[0..128], &A);
        @memcpy(pin[128..384], &curves.bls_g2);
        @memcpy(pin[384..512], &negA);
        @memcpy(pin[512..768], &curves.bls_g2);
        const out = try blsExec(ctx, P.bls12_pairing.execute, &pin, 32);
        try ctx.check(out[31] == 1 and curves.isZero(out[0..31]), "e(A,G2)*e(-A,G2) != 1");
    }
    try blsGarbage(ctx, in[16..]);
    return .ok;
}

fn blsGarbage(ctx: *Ctx, tail: []const u8) !void {
    const Exec = *const fn (Allocator, []const u8, u64) P.PrecompileError!P.PrecompileResult;
    const execs = [_]struct { f: Exec, out: usize }{
        .{ .f = P.bls12_g1_add.execute, .out = 128 },
        .{ .f = P.bls12_g1_mul.execute, .out = 128 },
        .{ .f = P.bls12_g2_add.execute, .out = 256 },
        .{ .f = P.bls12_map_fp_to_g1.execute, .out = 128 },
        .{ .f = P.bls12_map_fp2_to_g2.execute, .out = 256 },
    };
    const e = execs[ctx.rng.uintLessThan(usize, execs.len)];
    if (e.f(ctx.gpa, tail, 100_000_000)) |r| {
        defer r.deinit(ctx.gpa);
        try ctx.check(r.output.len == e.out, "BLS garbage: output length");
    } else |err| switch (err) {
        error.InvalidInput, error.InvalidPoint => {},
        else => return ctx.fail("BLS garbage: unexpected {s}", .{@errorName(err)}),
    }
}

// ============================================================================
// SSZ
// ============================================================================

/// Independent SSZ merkleization: pad chunks to a power of two, SHA-256 pairs.
fn oracleRoot(data: []const u8) [32]u8 {
    var layer: [256][32]u8 = undefined; // MAX_INPUT / 32 chunks rounded up
    var count = (data.len + 31) / 32;
    if (count == 0) return @splat(0);
    for (0..count) |i| {
        layer[i] = @splat(0);
        const end = @min(data.len, i * 32 + 32);
        @memcpy(layer[i][0 .. end - i * 32], data[i * 32 .. end]);
    }
    var width: usize = 1;
    while (width < count) width *= 2;
    for (count..width) |i| layer[i] = @splat(0);
    count = width;
    while (count > 1) : (count /= 2) {
        for (0..count / 2) |i| {
            var h = std.crypto.hash.sha2.Sha256.init(.{});
            h.update(&layer[2 * i]);
            h.update(&layer[2 * i + 1]);
            h.final(&layer[i]);
        }
    }
    return layer[0];
}

fn checkBasic(ctx: *Ctx, comptime T: type, comptime decode: anytype, comptime encode: anytype, bytes: []const u8) !void {
    if (decode(bytes)) |v| {
        try ctx.check(bytes.len == @sizeOf(T), "SSZ basic decode accepted wrong length");
        try ctx.check(std.mem.eql(u8, &encode(v), bytes), "SSZ basic encode(decode(x)) != x");
    } else |_| try ctx.check(bytes.len != @sizeOf(T), "SSZ basic decode rejected exact length");
}

/// Basic decoders accept exactly their width and round-trip; hashTreeRoot
/// equals an independent merkleizer; every MerkleTree proof verifies and a
/// corrupted sibling or proof length is rejected; bitlist sentinel position.
fn ssz(ctx: *Ctx) anyerror!Outcome {
    const in = try ctx.prepare(seedRandom);
    const a = ctx.gpa;
    const cut = in[0..@min(in.len, ctx.rng.uintLessThan(usize, 34))];
    try checkBasic(ctx, u8, Ssz.decodeUint8, Ssz.encodeUint8, cut);
    try checkBasic(ctx, u16, Ssz.decodeUint16, Ssz.encodeUint16, cut);
    try checkBasic(ctx, u32, Ssz.decodeUint32, Ssz.encodeUint32, cut);
    try checkBasic(ctx, u64, Ssz.decodeUint64, Ssz.encodeUint64, cut);
    try checkBasic(ctx, u256, Ssz.decodeUint256, Ssz.encodeUint256, cut);
    if (Ssz.decodeBool(cut)) |b| {
        try ctx.check(cut.len == 1 and cut[0] == @intFromBool(b), "SSZ bool decode accepted a non-0/1 byte");
    } else |_| try ctx.check(cut.len != 1 or cut[0] > 1, "SSZ bool decode rejected 0/1");

    const root = try Ssz.hashTreeRoot(a, in);
    try ctx.check(std.mem.eql(u8, &root, &oracleRoot(in)), "hashTreeRoot != independent merkleization");

    const nleaves: usize = @min(in.len / 32, 64);
    if (nleaves > 0) {
        const leaves = std.mem.bytesAsSlice([32]u8, in[0 .. nleaves * 32]);
        var copy: [64][32]u8 = undefined;
        for (leaves, 0..) |l, i| copy[i] = l;
        const tree = try Ssz.MerkleTree.from(a, copy[0..nleaves]);
        defer tree.deinit(a);
        const idx = ctx.rng.uintLessThan(usize, nleaves);
        const proof = try tree.getProof(a, idx);
        defer proof.deinit(a);
        try ctx.check(try Ssz.MerkleTree.verify(proof, tree.getRoot()), "valid Merkle proof rejected");
        if (proof.siblings.len > 0) {
            const s = ctx.rng.uintLessThan(usize, proof.siblings.len);
            proof.siblings[s][ctx.rng.uintLessThan(usize, 32)] ^= 1;
            try ctx.check(!try Ssz.MerkleTree.verify(proof, tree.getRoot()), "corrupted Merkle proof accepted");
            const short = Ssz.MerkleTree.Proof{ .leaf = proof.leaf, .siblings = proof.siblings[1..], .leaf_index = idx, .tree_depth = proof.tree_depth };
            try ctx.check(std.meta.isError(Ssz.MerkleTree.verify(short, tree.getRoot())), "short Merkle proof accepted");
        }
    }

    var bits: [256]bool = undefined;
    const nbits: usize = @min(in.len, bits.len);
    for (in[0..nbits], 0..) |b, i| bits[i] = b & 1 == 1;
    const bl = try Ssz.encodeBitlist(a, bits[0..nbits], 256);
    defer a.free(bl);
    try ctx.check(bl.len == nbits / 8 + 1 and bl[nbits / 8] >> @intCast(nbits % 8) == 1, "bitlist sentinel misplaced");
    for (bits[0..nbits], 0..) |b, i| try ctx.check(((bl[i / 8] >> @intCast(i % 8)) & 1 == 1) == b, "bitlist bit mismatch");
    if (Ssz.encodeBitlist(a, bits[0..nbits], nbits -| 1)) |over| {
        a.free(over);
        try ctx.check(nbits == 0, "bitlist max not enforced");
    } else |_| try ctx.check(nbits > 0, "bitlist rejected within max");
    return .ok;
}

// ============================================================================
// Hex
// ============================================================================

fn seedHex(ctx: *Ctx) !usize {
    const n = ctx.rng.uintLessThan(usize, 80);
    ctx.buf[0] = '0';
    ctx.buf[1] = 'x';
    for (ctx.buf[2 .. 2 + n]) |*c| c.* = gen.hexDigit(ctx.rng);
    return 2 + n;
}

fn isHexDigit(c: u8) bool {
    return std.ascii.isHex(c);
}

/// Accepted hex strings are exactly "0x" + even count of hex digits, and
/// re-encode to their lowercase form; u256 parse/format round-trips.
fn hex(ctx: *Ctx) anyerror!Outcome {
    const in = try ctx.prepare(seedHex);
    const a = ctx.gpa;
    var well_formed = in.len >= 2 and in[0] == '0' and in[1] == 'x' and (in.len - 2) % 2 == 0;
    if (well_formed) for (in[2..]) |c| {
        if (!isHexDigit(c)) well_formed = false;
    };
    const bytes = Hex.hexToBytes(a, in) catch |err| {
        if (isOom(err)) return err;
        try ctx.check(!well_formed, "hexToBytes rejected well-formed hex");
        try ctx.check(!(Hex.isHex(in) and in.len % 2 == 0), "isHex accepted what hexToBytes rejects");
        return .rejected;
    };
    defer a.free(bytes);
    try ctx.check(well_formed, "hexToBytes accepted malformed hex");
    try ctx.check(in.len == 2 or Hex.isHex(in), "isHex rejected accepted hex");
    const back = try Hex.bytesToHex(a, bytes);
    defer a.free(back);
    try ctx.check(back.len == in.len, "bytesToHex length");
    for (back, in) |x, y| try ctx.check(x == std.ascii.toLower(y), "bytesToHex != lowercase input");

    if (Hex.hexToU256(in)) |v| {
        const s = try Hex.u256ToHex(a, v);
        defer a.free(s);
        try ctx.check((Hex.hexToU256(s) catch return ctx.fail("u256ToHex output unparsable", .{})) == v, "u256 hex round-trip");
    } else |_| {}
    return .ok;
}

// ============================================================================
// Transactions
// ============================================================================

fn listLen(ctx: *Ctx, enc: []const u8) !usize {
    const d = Rlp.decode(ctx.gpa, enc, false) catch return ctx.fail("transaction encoding is not valid RLP", .{});
    defer d.data.deinit(ctx.gpa);
    return switch (d.data) {
        .List => |l| l.len,
        .String => ctx.fail("transaction encoding is not an RLP list", .{}),
    };
}

/// Every envelope encodes to valid RLP with the spec field count; a signed
/// legacy tx recovers its signer from the EIP-155 signing hash.
fn transaction(ctx: *Ctx) anyerror!Outcome {
    const a = ctx.gpa;
    const rng = ctx.rng;
    var data: [100]u8 = undefined;
    rng.bytes(&data);
    const dl = rng.uintLessThan(usize, data.len);
    var keys: [3][32]u8 = undefined;
    for (&keys) |*k| rng.bytes(k);
    const items = [_]Tx.AccessListItem{.{ .address = gen.randomAddress(rng), .storage_keys = keys[0..rng.uintLessThan(usize, 4)] }};
    const al: []const Tx.AccessListItem = items[0..rng.uintLessThan(usize, 2)];
    const to: ?Address = if (rng.boolean()) gen.randomAddress(rng) else null;
    const chain: u64 = 1 + rng.uintLessThan(u64, 1 << 40);
    const legacy = Tx.LegacyTransaction{ .nonce = rng.int(u64), .gas_price = rng.int(u128), .gas_limit = rng.int(u64), .to = to, .value = rng.int(u256), .data = data[0..dl], .v = 0, .r = @splat(0), .s = @splat(0) };
    const pre = try Tx.encodeLegacyForSigning(a, legacy, chain);
    defer a.free(pre);
    ctx.len = ctx.put(pre);
    try ctx.check(try listLen(ctx, pre) == 9, "EIP-155 preimage field count != 9");
    var key: [32]u8 = undefined;
    rng.bytes(&key);
    key[0] &= 0x7f;
    key[31] |= 1;
    const signed = try Tx.signLegacyTransaction(a, legacy, key, chain);
    const parity = signed.v - 35 - 2 * chain;
    try ctx.check(parity <= 1, "EIP-155 v out of range");
    const sig = Crypto.Signature{ .r = std.mem.readInt(u256, &signed.r, .big), .s = std.mem.readInt(u256, &signed.s, .big), .v = @intCast(27 + parity) };
    const rec = try Crypto.unaudited_recoverAddress(crypto.Hash.keccak256(pre), sig);
    const signer = (try Crypto.unaudited_getPublicKey(key)).toAddress();
    try ctx.check(std.mem.eql(u8, &rec.bytes, &signer.bytes), "legacy signature does not recover signer");
    const wire = try Tx.encodeLegacySigned(a, signed);
    defer a.free(wire);
    try ctx.check(try listLen(ctx, wire) == 9, "signed legacy field count != 9");

    const unsigned = rng.boolean();
    const sv: [32]u8 = if (unsigned) @splat(0) else keys[0];
    const t = Tx.Eip1559Transaction{ .chain_id = chain, .nonce = rng.int(u64), .max_priority_fee_per_gas = rng.int(u64), .max_fee_per_gas = rng.int(u256), .gas_limit = rng.int(u64), .to = to, .value = rng.int(u256), .data = data[0..dl], .access_list = al, .y_parity = if (unsigned) 0 else 1, .r = sv, .s = sv };
    const e1559 = try Tx.encodeEip1559ForSigning(a, t);
    defer a.free(e1559);
    try ctx.check(e1559[0] == 0x02 and try Tx.detectTransactionType(e1559) == .eip1559, "1559 type byte");
    try ctx.check(try listLen(ctx, e1559[1..]) == @as(usize, if (unsigned) 9 else 12), "1559 field count");
    const ea = try Tx.encodeAccessList(a, al);
    defer a.free(ea);
    try ctx.check(try listLen(ctx, ea) == al.len, "access list item count");
    return .ok;
}

fn seedAccessList(ctx: *Ctx) !usize {
    var keys: [4][32]u8 = undefined;
    for (&keys) |*k| ctx.rng.bytes(k);
    var entries: [3]AccessList.AccessListEntry = undefined;
    const n = ctx.rng.uintLessThan(usize, 4);
    for (entries[0..n]) |*e| e.* = .{ .address = gen.randomAddress(ctx.rng), .storage_keys = keys[0..ctx.rng.uintLessThan(usize, 5)] };
    const enc = try AccessList.encodeAccessList(ctx.gpa, entries[0..n]);
    defer ctx.gpa.free(enc);
    return ctx.put(enc);
}

/// Mutated EIP-2930 access lists: decode never crashes/leaks; accepted lists
/// re-encode identically and dedup keeps every (address, key).
fn accessList(ctx: *Ctx) anyerror!Outcome {
    const in = try ctx.prepare(seedAccessList);
    const a = ctx.gpa;
    const dec = AccessList.decodeAccessList(a, in) catch |err| {
        if (isOom(err)) return err;
        return .rejected;
    };
    defer {
        for (dec) |e| a.free(e.storage_keys);
        a.free(dec);
    }
    const re = try AccessList.encodeAccessList(a, dec);
    defer a.free(re);
    try ctx.check(std.mem.eql(u8, re, in), "encodeAccessList(decodeAccessList(x)) != x");
    const dd = try AccessList.deduplicateAccessList(a, dec);
    defer {
        for (dd) |e| a.free(e.storage_keys);
        a.free(dd);
    }
    for (dec) |e| for (e.storage_keys) |k| {
        try ctx.check(AccessList.isStorageKeyInAccessList(dd, e.address, k), "dedup dropped a key");
    };
    try ctx.check(AccessList.calculateAccessListGasCost(dd) <= AccessList.calculateAccessListGasCost(dec), "dedup increased gas cost");
    return .ok;
}

// ============================================================================
// Trie
// ============================================================================

fn seedTrie(ctx: *Ctx) !usize {
    const n = 8 + ctx.rng.uintLessThan(usize, 120);
    ctx.rng.bytes(ctx.buf[0..n]);
    return n;
}

const Kv = struct { key: [4]u8, klen: u8, val: [3]u8, live: bool };

/// Ops decoded from the input run against a model: `get` matches the model,
/// and the root equals a fresh trie built from the final set in reverse
/// order (insertion-order independence, canonical after deletes).
fn trie(ctx: *Ctx) anyerror!Outcome {
    const in = try ctx.prepare(seedTrie);
    var model: [32]Kv = undefined;
    var count: usize = 0;
    var t = Trie.init(ctx.gpa);
    defer t.deinit();
    var i: usize = 0;
    while (i + 4 <= in.len) : (i += 4) {
        const klen: u8 = 1 + in[i + 1] % 4;
        var key: [4]u8 = @splat(0);
        key[0] = in[i + 2] & 0x33; // shared prefixes
        key[1] = in[i + 3] & 0x0f;
        key[2] = in[i] >> 4;
        const slot = blk: {
            for (model[0..count], 0..) |kv, j| if (kv.klen == klen and std.mem.eql(u8, kv.key[0..klen], key[0..klen])) break :blk j;
            if (count == model.len) break :blk null;
            model[count] = .{ .key = key, .klen = klen, .val = undefined, .live = false };
            count += 1;
            break :blk count - 1;
        } orelse continue;
        if (in[i] & 3 == 0) {
            try t.delete(key[0..klen]);
            model[slot].live = false;
        } else {
            model[slot].val = .{ in[i], in[i + 3], 0x5a };
            try t.put(key[0..klen], &model[slot].val);
            model[slot].live = true;
        }
    }
    var fresh = Trie.init(ctx.gpa);
    defer fresh.deinit();
    var j = count;
    while (j > 0) {
        j -= 1;
        const kv = &model[j];
        const got = try t.get(kv.key[0..kv.klen]);
        if (kv.live) {
            try ctx.check(got != null and std.mem.eql(u8, got.?, &kv.val), "trie get != model");
            try fresh.put(kv.key[0..kv.klen], &kv.val);
        } else try ctx.check(got == null, "trie returned a deleted key");
    }
    const r1 = t.root_hash();
    const r2 = fresh.root_hash();
    try ctx.check((r1 == null) == (r2 == null), "trie emptiness differs from model");
    if (r1) |x| try ctx.check(std.mem.eql(u8, &x, &r2.?), "trie root depends on insertion/deletion history");
    return .ok;
}

// ============================================================================
// EIP-712
// ============================================================================

/// Insert `key -> val`, duplicating key and string/bytes payloads; the map
/// owns everything on success and nothing is leaked on failure.
fn putValue(a: Allocator, map: *std.StringHashMap(Eip712.MessageValue), key: []const u8, val: Eip712.MessageValue) !void {
    const k = try a.dupe(u8, key);
    errdefer a.free(k);
    const v: Eip712.MessageValue = switch (val) {
        .string => |x| .{ .string = try a.dupe(u8, x) },
        .bytes => |x| .{ .bytes = try a.dupe(u8, x) },
        else => val,
    };
    errdefer switch (v) {
        .string, .bytes => |x| a.free(x),
        else => {},
    };
    try map.put(k, v);
}

const Eip712Kind = struct { ty: []const u8, valid: bool };
const eip712_kinds = [_]Eip712Kind{
    .{ .ty = "uint256", .valid = true },  .{ .ty = "uint8", .valid = true },   .{ .ty = "uint7", .valid = false },
    .{ .ty = "int0", .valid = false },    .{ .ty = "int264", .valid = false }, .{ .ty = "bytes32", .valid = true },
    .{ .ty = "bytes33", .valid = false }, .{ .ty = "bytes0", .valid = false }, .{ .ty = "bool", .valid = true },
    .{ .ty = "uint08", .valid = false },  .{ .ty = "string", .valid = true },  .{ .ty = "Nope", .valid = false },
};

fn eip712Digest(a: Allocator, kind: Eip712Kind, val: Eip712.MessageValue, chain: u64, reverse: bool) ![32]u8 {
    var td = Eip712.TypedData.init(a);
    defer td.deinit(a);
    td.domain = try Eip712.create_domain(a, "Fuzz", "1", chain, null);
    td.primary_type = try a.dupe(u8, "M");
    try td.types.put(a, "M", &.{ .{ .name = "x", .type = kind.ty }, .{ .name = "note", .type = "string" } });
    if (reverse) try putValue(a, &td.message, "note", .{ .string = "n" });
    try putValue(a, &td.message, "x", val);
    if (!reverse) try putValue(a, &td.message, "note", .{ .string = "n" });
    return Eip712.unaudited_hashTypedData(a, &td);
}

/// Hash typed data with a randomly chosen field type. Valid types hash
/// identically regardless of message-key insertion order; invalid type names
/// (`uint7`, `bytes33`, `int0`, `uint08`, unknown structs) are rejected.
fn eip712(ctx: *Ctx) anyerror!Outcome {
    const kind = eip712_kinds[ctx.rng.uintLessThan(usize, eip712_kinds.len)];
    var raw: [32]u8 = undefined;
    ctx.rng.bytes(&raw);
    ctx.len = ctx.put(kind.ty);
    const val: Eip712.MessageValue = if (std.mem.startsWith(u8, kind.ty, "bytes"))
        .{ .bytes = raw[0..@min(32, std.fmt.parseInt(usize, kind.ty[5..], 10) catch 0)] }
    else if (std.mem.eql(u8, kind.ty, "bool"))
        .{ .boolean = ctx.rng.boolean() }
    else if (std.mem.eql(u8, kind.ty, "string"))
        .{ .string = raw[0..ctx.rng.uintLessThan(usize, 32)] }
    else
        .{ .number = ctx.rng.int(u8) };
    const chain = ctx.rng.int(u32);
    const d0 = eip712Digest(ctx.gpa, kind, val, chain, false) catch |err| {
        if (isOom(err)) return err;
        try ctx.check(!kind.valid, "valid EIP-712 type rejected");
        return .rejected;
    };
    try ctx.check(kind.valid, "invalid EIP-712 type accepted");
    const d1 = try eip712Digest(ctx.gpa, kind, val, chain, true);
    try ctx.check(std.mem.eql(u8, &d0, &d1), "EIP-712 digest depends on message insertion order");
    return .ok;
}

// ============================================================================
// ModExp
// ============================================================================

fn seedModexp(ctx: *Ctx) !usize {
    var lens: [3]u8 = undefined;
    for (&lens) |*l| l.* = ctx.rng.uintLessThan(u8, 20);
    var n: usize = 0;
    for (lens) |l| {
        @memset(ctx.buf[n .. n + 32], 0);
        ctx.buf[n + 31] = l;
        n += 32;
    }
    const body = @as(usize, lens[0]) + lens[1] + lens[2];
    ctx.rng.bytes(ctx.buf[n .. n + body]);
    return n + body;
}

fn readPadded(in: []const u8, start: usize, len: usize) u256 {
    var v: u256 = 0;
    for (0..len) |i| v = (v << 8) | (if (start + i < in.len) in[start + i] else 0);
    return v;
}

/// MODEXP precompile vs an independent u256 square-and-multiply oracle when
/// the modulus fits 128 bits; otherwise only shape, gas and no-crash checks.
fn modexp(ctx: *Ctx) anyerror!Outcome {
    const in = try ctx.prepare(seedModexp);
    const forks = [_]primitives.Hardfork{ .BYZANTIUM, .BERLIN, .PRAGUE, .OSAKA };
    const fork = forks[ctx.rng.uintLessThan(usize, forks.len)];
    const r = P.modexp.execute(ctx.gpa, in, 50_000_000, fork) catch |err| switch (err) {
        error.OutOfGas, error.InvalidInput => return .rejected,
        else => return ctx.fail("MODEXP unexpected {s}", .{@errorName(err)}),
    };
    defer r.deinit(ctx.gpa);
    const bl = readPadded(in, 0, 32);
    const el = readPadded(in, 32, 32);
    const ml = readPadded(in, 64, 32);
    try ctx.check(r.output.len == ml, "MODEXP output length != mod_len");
    if (bl > 16 or el > 16 or ml > 16 or ml == 0) return .ok;
    const b = readPadded(in, 96, @intCast(bl));
    const e = readPadded(in, 96 + @as(usize, @intCast(bl)), @intCast(el));
    const m = readPadded(in, 96 + @as(usize, @intCast(bl + el)), @intCast(ml));
    var expect: u256 = 0;
    if (m != 0) {
        expect = 1 % m;
        var base = b % m;
        var exp = e;
        while (exp > 0) : (exp >>= 1) {
            if (exp & 1 == 1) expect = (expect * base) % m;
            base = (base * base) % m;
        }
    }
    try ctx.check(readPadded(r.output, 0, r.output.len) == expect, "MODEXP != u256 oracle");
    return .ok;
}

// ============================================================================
// SHA-256 / RIPEMD-160 / IDENTITY / BLAKE2F precompiles
// ============================================================================

fn seedBlake(ctx: *Ctx) !usize {
    const n: usize = if (ctx.rng.boolean()) 213 else ctx.rng.uintLessThan(usize, 300);
    ctx.rng.bytes(ctx.buf[0..n]);
    if (n == 213) {
        std.mem.writeInt(u32, ctx.buf[0..4], ctx.rng.uintLessThan(u32, 64), .big);
        ctx.buf[212] = ctx.rng.uintLessThan(u8, 2);
    }
    return n;
}

/// SHA256 == std, IDENTITY copies, RIPEMD160 is a left-padded 20-byte digest,
/// all with the word-based gas formula; BLAKE2F accepts exactly 213 bytes with
/// final flag 0/1 and charges `rounds` gas.
fn hashPrecompiles(ctx: *Ctx) anyerror!Outcome {
    const in = try ctx.prepare(seedBlake);
    const a = ctx.gpa;
    const words: u64 = (in.len + 31) / 32;
    {
        const r = try P.sha256.execute(a, in, 1_000_000);
        defer r.deinit(a);
        var ref: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(in, &ref, .{});
        try ctx.check(std.mem.eql(u8, &ref, r.output) and r.gas_used == 60 + 12 * words, "SHA256 output/gas");
    }
    {
        const r = try P.identity.execute(a, in, 1_000_000);
        defer r.deinit(a);
        try ctx.check(std.mem.eql(u8, in, r.output) and r.gas_used == 15 + 3 * words, "IDENTITY output/gas");
    }
    {
        const r = try P.ripemd160.execute(a, in, 1_000_000);
        defer r.deinit(a);
        try ctx.check(r.output.len == 32 and curves.isZero(r.output[0..12]) and r.gas_used == 600 + 120 * words, "RIPEMD160 output/gas");
    }
    const r = P.blake2f.execute(a, in, 1_000_000) catch |err| {
        if (isOom(err)) return err;
        const well = in.len == 213 and in[212] <= 1;
        try ctx.check(!well or std.mem.readInt(u32, in[0..4], .big) > 1_000_000, "BLAKE2F rejected well-formed input");
        return .rejected;
    };
    defer r.deinit(a);
    try ctx.check(in.len == 213 and in[212] <= 1, "BLAKE2F accepted malformed input");
    try ctx.check(r.output.len == 64 and r.gas_used == std.mem.readInt(u32, in[0..4], .big), "BLAKE2F output/gas");
    return .ok;
}
