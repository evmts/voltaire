//! ARMv8.2-A FEAT_SHA3 hardware-accelerated Keccak-256 (`eor3`, `rax1`, `xar`, `bcax`).
//!
//! Keeps all 25 Keccak-f[1600] 64-bit lanes resident in NEON registers `v0..v24`
//! across every round and across consecutive 136-byte blocks with zero stack spills.
//! Falls back cleanly to `std.crypto.hash.sha3.Keccak256` when the compile target
//! does not guarantee `FEAT_SHA3`.

const std = @import("std");
const builtin = @import("builtin");

pub const has_arm64_sha3: bool = blk: {
    if (builtin.cpu.arch != .aarch64) break :blk false;
    break :blk std.Target.aarch64.featureSetHas(builtin.cpu.features, .sha3) or builtin.os.tag == .macos;
};

const RATE: usize = 136;

const ROUND_CONSTANTS: [24]u64 = .{
    0x0000000000000001, 0x0000000000008082, 0x800000000000808a, 0x8000000080008000,
    0x000000000000808b, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
    0x000000000000008a, 0x0000000000000088, 0x0000000080008009, 0x000000008000000a,
    0x000000008000808b, 0x800000000000008b, 0x8000000000008089, 0x8000000000008003,
    0x8000000000008002, 0x8000000000000080, 0x000000000000800a, 0x800000008000000a,
    0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
};

// Rotation offsets rho[x + 5*y]
const RHO: [25]u6 = .{
    0,  1,  62, 28, 27,
    36, 44, 6,  55, 20,
    3,  10, 43, 25, 39,
    41, 45, 15, 21, 8,
    18, 2,  61, 56, 14,
};

// Pi destination: B[PI_DST[i]] = ROL(A[i], RHO[i])
const PI_DST: [25]u5 = .{
    0,  10, 20, 5,  15,
    16, 1,  11, 21, 6,
    7,  17, 2,  12, 22,
    23, 8,  18, 3,  13,
    14, 24, 9,  19, 4,
};

fn comptimeU8Str(comptime v: usize) []const u8 {
    comptime {
        if (v < 10) return &[_]u8{'0' + @as(u8, v)};
        if (v < 100) return &[_]u8{ '0' + @as(u8, v / 10), '0' + @as(u8, v % 10) };
        return &[_]u8{ '0' + @as(u8, v / 100), '0' + @as(u8, (v / 10) % 10), '0' + @as(u8, v % 10) };
    }
}

fn genRoundAsm() []const u8 {
    @setEvalBranchQuota(20000);
    comptime {
        var s: []const u8 = "";

        // Theta 1: C[x] in v25..v29
        for (0..5) |x| {
            const c = comptimeU8Str(25 + x);
            const a0 = comptimeU8Str(x);
            const a1 = comptimeU8Str(x + 5);
            const a2 = comptimeU8Str(x + 10);
            const a3 = comptimeU8Str(x + 15);
            const a4 = comptimeU8Str(x + 20);
            s = s ++ "eor3 v" ++ c ++ ".16b, v" ++ a0 ++ ".16b, v" ++ a1 ++ ".16b, v" ++ a2 ++ ".16b\n";
            s = s ++ "eor3 v" ++ c ++ ".16b, v" ++ c ++ ".16b, v" ++ a3 ++ ".16b, v" ++ a4 ++ ".16b\n";
        }

        // Theta 2: D[0..4] into v30, v31, v26, v27, v28
        // C[0..4] are in v25, v26, v27, v28, v29
        s = s ++ "rax1 v30.2d, v29.2d, v26.2d\n"; // D[0] = C[4] ^ ROL(C[1], 1)
        s = s ++ "rax1 v31.2d, v25.2d, v27.2d\n"; // D[1] = C[0] ^ ROL(C[2], 1)
        s = s ++ "rax1 v26.2d, v26.2d, v28.2d\n"; // D[2] = C[1] ^ ROL(C[3], 1)
        s = s ++ "rax1 v27.2d, v27.2d, v29.2d\n"; // D[3] = C[2] ^ ROL(C[4], 1)
        s = s ++ "rax1 v28.2d, v28.2d, v25.2d\n"; // D[4] = C[3] ^ ROL(C[0], 1)

        const d_regs = [5]usize{ 30, 31, 26, 27, 28 };

        // Theta-apply + Rho + Pi:
        // Fixed point lane 0 (rho = 0)
        s = s ++ "eor v0.16b, v0.16b, v30.16b\n";

        // Build inverse Pi mapping: PI_SRC[dst] = src
        var pi_src: [25]usize = undefined;
        for (0..25) |src| {
            pi_src[PI_DST[src]] = src;
        }

        // Walk backwards around the single 24-cycle starting at dst = 1.
        // Save v1 in v25 so it is available for the final write into dst = PI_DST[1] = 10.
        s = s ++ "mov v25.16b, v1.16b\n";
        var dst: usize = 1;
        for (0..23) |_| {
            const src = pi_src[dst];
            const d_reg = comptimeU8Str(d_regs[src % 5]);
            const ror_amt = comptimeU8Str(64 - @as(usize, RHO[src]));
            s = s ++ "xar v" ++ comptimeU8Str(dst) ++ ".2d, v" ++ comptimeU8Str(src) ++ ".2d, v" ++ d_reg ++ ".2d, #" ++ ror_amt ++ "\n";
            dst = src;
        }
        // Final edge: dst == PI_DST[1] (10), src == 1 (saved in v25)
        {
            const d_reg = comptimeU8Str(d_regs[1]);
            const ror_amt = comptimeU8Str(64 - @as(usize, RHO[1]));
            s = s ++ "xar v" ++ comptimeU8Str(dst) ++ ".2d, v25.2d, v" ++ d_reg ++ ".2d, #" ++ ror_amt ++ "\n";
        }

        // Chi: A[x,y] = B[x,y] ^ (B[x+2,y] & ~B[x+1,y]) using bcax
        for (0..5) |y| {
            const r0 = comptimeU8Str(y * 5 + 0);
            const r1 = comptimeU8Str(y * 5 + 1);
            const r2 = comptimeU8Str(y * 5 + 2);
            const r3 = comptimeU8Str(y * 5 + 3);
            const r4 = comptimeU8Str(y * 5 + 4);
            s = s ++ "bcax v25.16b, v" ++ r0 ++ ".16b, v" ++ r2 ++ ".16b, v" ++ r1 ++ ".16b\n";
            s = s ++ "bcax v26.16b, v" ++ r1 ++ ".16b, v" ++ r3 ++ ".16b, v" ++ r2 ++ ".16b\n";
            s = s ++ "bcax v" ++ r2 ++ ".16b, v" ++ r2 ++ ".16b, v" ++ r4 ++ ".16b, v" ++ r3 ++ ".16b\n";
            s = s ++ "bcax v" ++ r3 ++ ".16b, v" ++ r3 ++ ".16b, v" ++ r0 ++ ".16b, v" ++ r4 ++ ".16b\n";
            s = s ++ "bcax v" ++ r4 ++ ".16b, v" ++ r4 ++ ".16b, v" ++ r1 ++ ".16b, v" ++ r0 ++ ".16b\n";
            s = s ++ "mov v" ++ r0 ++ ".16b, v25.16b\n";
            s = s ++ "mov v" ++ r1 ++ ".16b, v26.16b\n";
        }

        // Iota: A[0] ^= *rc_ptr++ (broadcast across both 64-bit lanes for 1x and 2x kernels)
        s = s ++ "ld1r {v25.2d}, [%[rc]], #8\n";
        s = s ++ "eor v0.16b, v0.16b, v25.16b\n";

        return s;
    }
}

fn genLoad2xStateAsm() []const u8 {
    comptime {
        var s: []const u8 = "";
        for (0..17) |i| {
            const off = comptimeU8Str(i * 8);
            const vi = comptimeU8Str(i);
            s = s ++ "ldr d" ++ vi ++ ", [%[t0], #" ++ off ++ "]\n";
            s = s ++ "ldr d25, [%[t1], #" ++ off ++ "]\n";
            s = s ++ "ins v" ++ vi ++ ".d[1], v25.d[0]\n";
        }
        for (17..25) |i| {
            const vi = comptimeU8Str(i);
            s = s ++ "movi v" ++ vi ++ ".2d, #0\n";
        }
        return s;
    }
}

fn genKeccak2xKernelAsm() []const u8 {
    @setEvalBranchQuota(100000);
    comptime {
        return ".arch_extension sha3\n" ++
            genLoad2xStateAsm() ++
            "mov %[rc], %[rc_base]\n" ++
            "mov %[cnt], #24\n" ++
            "1:\n" ++
            genRoundAsm() ++
            "subs %[cnt], %[cnt], #1\n" ++
            "b.ne 1b\n" ++
            "stp d0, d1, [%[o0]]\n" ++
            "stp d2, d3, [%[o0], #16]\n" ++
            "st1 {v0.d}[1], [%[o1]], #8\n" ++
            "st1 {v1.d}[1], [%[o1]], #8\n" ++
            "st1 {v2.d}[1], [%[o1]], #8\n" ++
            "st1 {v3.d}[1], [%[o1]], #8\n";
    }
}

fn genAbsorbRateAsm(comptime ptr_reg: []const u8) []const u8 {
    comptime {
        var s: []const u8 = "";
        for (0..17) |i| {
            const off = comptimeU8Str(i * 8);
            const vi = comptimeU8Str(i);
            s = s ++ "ldr d25, [" ++ ptr_reg ++ ", #" ++ off ++ "]\n";
            s = s ++ "eor v" ++ vi ++ ".8b, v" ++ vi ++ ".8b, v25.8b\n";
        }
        return s;
    }
}

fn genZeroStateAsm() []const u8 {
    comptime {
        var s: []const u8 = "";
        for (0..25) |i| {
            const vi = comptimeU8Str(i);
            s = s ++ "movi d" ++ vi ++ ", #0\n";
        }
        return s;
    }
}

fn genKeccakKernelAsm() []const u8 {
    @setEvalBranchQuota(100000);
    comptime {
        return ".arch_extension sha3\n" ++
            genZeroStateAsm() ++
            "1:\n" ++
            "cmp %[total_blocks], #1\n" ++
            "b.eq 2f\n" ++
            genAbsorbRateAsm("%[in_ptr]") ++
            "add %[in_ptr], %[in_ptr], #136\n" ++
            "b 3f\n" ++
            "2:\n" ++
            genAbsorbRateAsm("%[tail_ptr]") ++
            "3:\n" ++
            "mov %[rc], %[rc_base]\n" ++
            "mov %[cnt], #24\n" ++
            "4:\n" ++
            genRoundAsm() ++
            "subs %[cnt], %[cnt], #1\n" ++
            "b.ne 4b\n" ++
            "subs %[total_blocks], %[total_blocks], #1\n" ++
            "b.ne 1b\n" ++
            "stp d0, d1, [%[out_ptr]]\n" ++
            "stp d2, d3, [%[out_ptr], #16]\n";
    }
}

fn keccak256Arm64Impl(data: []const u8, out: *[32]u8) void {
    const nblocks: usize = data.len / RATE;
    const rem_offset: usize = nblocks * RATE;
    const rem_len: usize = data.len - rem_offset;

    var tail: [RATE]u8 align(8) = @splat(0);
    if (rem_len > 0) {
        @memcpy(tail[0..rem_len], data[rem_offset..]);
    }
    tail[rem_len] ^= 0x01;
    tail[RATE - 1] ^= 0x80;

    var in_ptr: [*]const u8 = data.ptr;
    var total_blocks: usize = nblocks + 1;
    var rc_cur: [*]const u64 = undefined;
    var cnt: usize = undefined;

    asm volatile (genKeccakKernelAsm()
        : [in_ptr] "+&r" (in_ptr),
          [total_blocks] "+&r" (total_blocks),
          [rc] "=&r" (rc_cur),
          [cnt] "=&r" (cnt),
        : [tail_ptr] "r" (&tail),
          [out_ptr] "r" (out),
          [rc_base] "r" (&ROUND_CONSTANTS),
        : .{
          .v0 = true,
          .v1 = true,
          .v2 = true,
          .v3 = true,
          .v4 = true,
          .v5 = true,
          .v6 = true,
          .v7 = true,
          .v8 = true,
          .v9 = true,
          .v10 = true,
          .v11 = true,
          .v12 = true,
          .v13 = true,
          .v14 = true,
          .v15 = true,
          .v16 = true,
          .v17 = true,
          .v18 = true,
          .v19 = true,
          .v20 = true,
          .v21 = true,
          .v22 = true,
          .v23 = true,
          .v24 = true,
          .v25 = true,
          .v26 = true,
          .v27 = true,
          .v28 = true,
          .v29 = true,
          .v30 = true,
          .v31 = true,
          .nzcv = true,
          .memory = true,
        });
}

fn keccak256x2Arm64Impl(data0: []const u8, data1: []const u8, out0: *[32]u8, out1: *[32]u8) void {
    std.debug.assert(data0.len < RATE and data1.len < RATE);
    var tail0: [RATE]u8 align(8) = @splat(0);
    var tail1: [RATE]u8 align(8) = @splat(0);
    if (data0.len > 0) @memcpy(tail0[0..data0.len], data0);
    tail0[data0.len] ^= 0x01;
    tail0[RATE - 1] ^= 0x80;

    if (data1.len > 0) @memcpy(tail1[0..data1.len], data1);
    tail1[data1.len] ^= 0x01;
    tail1[RATE - 1] ^= 0x80;

    var o1_ptr: [*]u8 = out1;
    var rc_cur: [*]const u64 = undefined;
    var cnt: usize = undefined;

    asm volatile (genKeccak2xKernelAsm()
        : [o1] "+&r" (o1_ptr),
          [rc] "=&r" (rc_cur),
          [cnt] "=&r" (cnt),
        : [t0] "r" (&tail0),
          [t1] "r" (&tail1),
          [o0] "r" (out0),
          [rc_base] "r" (&ROUND_CONSTANTS),
        : .{
          .v0 = true,
          .v1 = true,
          .v2 = true,
          .v3 = true,
          .v4 = true,
          .v5 = true,
          .v6 = true,
          .v7 = true,
          .v8 = true,
          .v9 = true,
          .v10 = true,
          .v11 = true,
          .v12 = true,
          .v13 = true,
          .v14 = true,
          .v15 = true,
          .v16 = true,
          .v17 = true,
          .v18 = true,
          .v19 = true,
          .v20 = true,
          .v21 = true,
          .v22 = true,
          .v23 = true,
          .v24 = true,
          .v25 = true,
          .v26 = true,
          .v27 = true,
          .v28 = true,
          .v29 = true,
          .v30 = true,
          .v31 = true,
          .nzcv = true,
          .memory = true,
        });
}

/// 2-way parallel Keccak-256: hashes two independent messages simultaneously in
/// the two 64-bit NEON lanes of v0..v24 (~2x throughput on Apple Silicon / ARMv8.2 SHA3).
pub inline fn hash2x(data0: []const u8, data1: []const u8, out0: *[32]u8, out1: *[32]u8) void {
    if (!@inComptime() and comptime has_arm64_sha3) {
        if (data0.len < RATE and data1.len < RATE) {
            keccak256x2Arm64Impl(data0, data1, out0, out1);
            return;
        }
    }
    hash(data0, out0);
    hash(data1, out1);
}

/// Fast Keccak-256: uses ARMv8.2 FEAT_SHA3 hardware instructions when available,
/// falling back to `std.crypto.hash.sha3.Keccak256` otherwise (or at comptime).
pub inline fn hash(data: []const u8, out: *[32]u8) void {
    if (!@inComptime() and comptime has_arm64_sha3) {
        keccak256Arm64Impl(data, out);
    } else {
        std.crypto.hash.sha3.Keccak256.hash(data, out, .{});
    }
}

pub inline fn digest(data: []const u8) [32]u8 {
    var out: [32]u8 = undefined;
    hash(data, &out);
    return out;
}

test "keccak_arm64 matches std Keccak256 across edge cases and random lengths" {
    const cases = [_][]const u8{
        "",
        "a",
        "abc",
        "hello world",
        "transfer(address,uint256)",
        &@as([32]u8, @splat(0xab)),
        &@as([135]u8, @splat(0xcd)),
        &@as([136]u8, @splat(0xef)),
        &@as([137]u8, @splat(0x12)),
        &@as([271]u8, @splat(0x34)),
        &@as([272]u8, @splat(0x56)),
        &@as([273]u8, @splat(0x78)),
        &@as([4096]u8, @splat(0x9a)),
    };
    for (cases) |input| {
        var expected: [32]u8 = undefined;
        std.crypto.hash.sha3.Keccak256.hash(input, &expected, .{});
        var actual: [32]u8 = undefined;
        hash(input, &actual);
        try std.testing.expectEqualSlices(u8, &expected, &actual);
    }

    var prng = std.Random.DefaultPrng.init(0xdeadbeef12345678);
    const rng = prng.random();
    var buf: [2048]u8 = undefined;
    for (0..200) |_| {
        const len = rng.intRangeAtMost(usize, 0, buf.len);
        rng.bytes(buf[0..len]);
        var expected: [32]u8 = undefined;
        std.crypto.hash.sha3.Keccak256.hash(buf[0..len], &expected, .{});
        var actual: [32]u8 = undefined;
        hash(buf[0..len], &actual);
        try std.testing.expectEqualSlices(u8, &expected, &actual);
    }

    // Verify 2-way parallel hash2x matches std Keccak256 across random pairs
    var buf2: [135]u8 = undefined;
    for (0..100) |_| {
        const len0 = rng.intRangeAtMost(usize, 0, 135);
        const len1 = rng.intRangeAtMost(usize, 0, 135);
        rng.bytes(buf[0..len0]);
        rng.bytes(buf2[0..len1]);
        var exp0: [32]u8 = undefined;
        var exp1: [32]u8 = undefined;
        std.crypto.hash.sha3.Keccak256.hash(buf[0..len0], &exp0, .{});
        std.crypto.hash.sha3.Keccak256.hash(buf2[0..len1], &exp1, .{});
        var act0: [32]u8 = undefined;
        var act1: [32]u8 = undefined;
        hash2x(buf[0..len0], buf2[0..len1], &act0, &act1);
        try std.testing.expectEqualSlices(u8, &exp0, &act0);
        try std.testing.expectEqualSlices(u8, &exp1, &act1);
    }
}
