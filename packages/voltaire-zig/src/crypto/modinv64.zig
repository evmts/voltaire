//! Variable-time modular inversion in batches of 62 binary GCD steps.
//!
//! Computes `x^{-1} mod M` for any odd 254..256-bit modulus `M` and `0 < x < M`
//! with `gcd(x, M) = 1`. The signed 62-bit limbs and transition matrices are
//! those of libsecp256k1's safegcd. The step is not: it adds or subtracts `f`,
//! whichever clears two or more bits of `g`, so libsecp256k1's proven bound of
//! 12 batches does not apply. Each swap lowers `max(|f|, |g|)`, so the loop
//! ends for every input. Use it only for public inputs, such as the EVM
//! precompiles `ecrecover` and `bn254`.

const std = @import("std");

/// Signed 310-bit integer in five 62-bit signed limbs: sum(v[i] * 2^(62*i)).
pub const Signed62 = [5]i64;

const M62: i64 = (@as(i64, 1) << 62) - 1;
const M62_U64: u64 = (@as(u64, 1) << 62) - 1;

pub const ModInfo = struct {
    /// Modulus M in five 62-bit limbs (all non-negative, < 2^62).
    modulus: Signed62,
    /// M^{-1} mod 2^62 (odd).
    modulus_inv62: u64,

    pub fn init(comptime mod_u256: u256) ModInfo {
        @setEvalBranchQuota(10_000);
        var limbs: Signed62 = undefined;
        var tmp = mod_u256;
        inline for (0..5) |i| {
            limbs[i] = @intCast(tmp & M62_U64);
            tmp >>= 62;
        }
        const m0: u64 = @intCast(mod_u256 & std.math.maxInt(u64));
        var inv: u64 = 1;
        inline for (0..6) |_| {
            inv *%= 2 -% m0 *% inv;
        }
        return .{
            .modulus = limbs,
            .modulus_inv62 = inv & M62_U64,
        };
    }
};

const Trans2x2 = struct {
    u: i64,
    v: i64,
    q: i64,
    r: i64,
};

inline fn fromU256(x: u256) Signed62 {
    return .{
        @intCast(x & M62_U64),
        @intCast((x >> 62) & M62_U64),
        @intCast((x >> 124) & M62_U64),
        @intCast((x >> 186) & M62_U64),
        @intCast(x >> 248),
    };
}

inline fn toU256(a: Signed62) u256 {
    // Assumes a is normalized in [0, 2^256) with non-negative 62-bit limbs.
    return @as(u256, @intCast(a[0])) |
        (@as(u256, @intCast(a[1])) << 62) |
        (@as(u256, @intCast(a[2])) << 124) |
        (@as(u256, @intCast(a[3])) << 186) |
        (@as(u256, @intCast(a[4])) << 248);
}

inline fn isZero(a: Signed62) bool {
    return (a[0] | a[1] | a[2] | a[3] | a[4]) == 0;
}

/// 62 variable-time plus-minus GCD steps on the low 64 bits of (f, g).
/// Returns updated `eta` and unimodular transition matrix `t` such that:
///   (f', g') = 2^{-62} * t * (f, g)
/// with |u| + |v| <= 2^62 and |q| + |r| <= 2^62.
fn divsteps62Var(eta_in: i32, f0_in: u64, g0_in: u64, t: *Trans2x2) i32 {
    var u: i64 = 1;
    var v: i64 = 0;
    var q: i64 = 0;
    var r: i64 = 1;
    var f: u64 = f0_in;
    var g: u64 = g0_in;
    var eta: i32 = eta_in;
    var i: u32 = 62;

    while (true) {
        // Count trailing zeros of g, capped at remaining steps `i`.
        const zeros: u6 = if (g == 0) @intCast(i) else @intCast(@min(i, @as(u32, @ctz(g))));
        g >>= zeros;
        u <<= zeros;
        v <<= zeros;
        eta -= @as(i32, zeros);
        i -= @as(u32, zeros);

        if (i == 0) break;

        // Now g is odd and i > 0.
        if (eta < 0) {
            eta = -eta;
            const tmp_f = f;
            f = g;
            g = 0 -% tmp_f;
            const tmp_u = u;
            const tmp_v = v;
            u = q;
            v = r;
            q = -tmp_u;
            r = -tmp_v;
        }

        // Choose g + f or g - f so that g becomes divisible by at least 4
        // (both f and g are odd, so one of g + f, g - f is 0 mod 4).
        if (((g +% f) & 3) == 0) {
            g +%= f;
            q += u;
            r += v;
        } else {
            g -%= f;
            q -= u;
            r -= v;
        }
    }

    t.* = .{ .u = u, .v = v, .q = q, .r = r };
    return eta;
}

/// Apply `(f, g) <- (t * (f, g)) >> 62`. Exact divisibility by 2^62 is guaranteed.
inline fn updateFG62(f: *Signed62, g: *Signed62, t: Trans2x2) void {
    const u: i128 = t.u;
    const v: i128 = t.v;
    const q: i128 = t.q;
    const r: i128 = t.r;

    const f0: i128 = f[0];
    const f1: i128 = f[1];
    const f2: i128 = f[2];
    const f3: i128 = f[3];
    const f4: i128 = f[4];

    const g0: i128 = g[0];
    const g1: i128 = g[1];
    const g2: i128 = g[2];
    const g3: i128 = g[3];
    const g4: i128 = g[4];

    // New f = (u*f + v*g) >> 62
    var cf: i128 = u * f0 + v * g0;
    cf >>= 62;
    cf += u * f1 + v * g1;
    f[0] = @as(i64, @truncate(cf)) & M62;
    cf >>= 62;
    cf += u * f2 + v * g2;
    f[1] = @as(i64, @truncate(cf)) & M62;
    cf >>= 62;
    cf += u * f3 + v * g3;
    f[2] = @as(i64, @truncate(cf)) & M62;
    cf >>= 62;
    cf += u * f4 + v * g4;
    f[3] = @as(i64, @truncate(cf)) & M62;
    f[4] = @intCast(cf >> 62);

    // New g = (q*f + r*g) >> 62
    var cg: i128 = q * f0 + r * g0;
    cg >>= 62;
    cg += q * f1 + r * g1;
    g[0] = @as(i64, @truncate(cg)) & M62;
    cg >>= 62;
    cg += q * f2 + r * g2;
    g[1] = @as(i64, @truncate(cg)) & M62;
    cg >>= 62;
    cg += q * f3 + r * g3;
    g[2] = @as(i64, @truncate(cg)) & M62;
    cg >>= 62;
    cg += q * f4 + r * g4;
    g[3] = @as(i64, @truncate(cg)) & M62;
    g[4] = @intCast(cg >> 62);
}

/// Apply `(d, e) <- (t * (d, e)) / 2^62 mod M`, keeping `d, e` bounded in `(-2M, M)`.
inline fn updateDE62(d: *Signed62, e: *Signed62, t: Trans2x2, comptime modinfo: ModInfo) void {
    const u: i128 = t.u;
    const v: i128 = t.v;
    const q: i128 = t.q;
    const r: i128 = t.r;

    const m0: i128 = modinfo.modulus[0];
    const m1: i128 = modinfo.modulus[1];
    const m2: i128 = modinfo.modulus[2];
    const m3: i128 = modinfo.modulus[3];
    const m4: i128 = modinfo.modulus[4];

    const d0: i128 = d[0];
    const d1: i128 = d[1];
    const d2: i128 = d[2];
    const d3: i128 = d[3];
    const d4: i128 = d[4];

    const e0: i128 = e[0];
    const e1: i128 = e[1];
    const e2: i128 = e[2];
    const e3: i128 = e[3];
    const e4: i128 = e[4];

    // Pre-bias md/me by sign of (d, e) to keep outputs strictly inside (-2M, M),
    // following libsecp256k1's `secp256k1_modinv64_update_de_62`.
    const sd: i64 = d[4] >> 63; // -1 if d < 0, 0 otherwise
    const se: i64 = e[4] >> 63; // -1 if e < 0, 0 otherwise

    var md: i64 = (t.u & sd) + (t.v & se);
    var me: i64 = (t.q & sd) + (t.r & se);

    // Adjust md, me mod 2^62 so that u*d + v*e + md*M == 0 (mod 2^62)
    var cd: i128 = u * d0 + v * e0;
    var ce: i128 = q * d0 + r * e0;

    const cd_lo: u64 = @truncate(@as(u128, @bitCast(cd)));
    const ce_lo: u64 = @truncate(@as(u128, @bitCast(ce)));
    md -= @intCast((modinfo.modulus_inv62 *% cd_lo +% @as(u64, @bitCast(md))) & M62_U64);
    me -= @intCast((modinfo.modulus_inv62 *% ce_lo +% @as(u64, @bitCast(me))) & M62_U64);

    const md128: i128 = md;
    const me128: i128 = me;

    cd += m0 * md128;
    ce += m0 * me128;
    cd >>= 62;
    ce >>= 62;

    cd += u * d1 + v * e1 + m1 * md128;
    ce += q * d1 + r * e1 + m1 * me128;
    d[0] = @as(i64, @truncate(cd)) & M62;
    e[0] = @as(i64, @truncate(ce)) & M62;
    cd >>= 62;
    ce >>= 62;

    cd += u * d2 + v * e2 + m2 * md128;
    ce += q * d2 + r * e2 + m2 * me128;
    d[1] = @as(i64, @truncate(cd)) & M62;
    e[1] = @as(i64, @truncate(ce)) & M62;
    cd >>= 62;
    ce >>= 62;

    cd += u * d3 + v * e3 + m3 * md128;
    ce += q * d3 + r * e3 + m3 * me128;
    d[2] = @as(i64, @truncate(cd)) & M62;
    e[2] = @as(i64, @truncate(ce)) & M62;
    cd >>= 62;
    ce >>= 62;

    cd += u * d4 + v * e4 + m4 * md128;
    ce += q * d4 + r * e4 + m4 * me128;
    d[3] = @as(i64, @truncate(cd)) & M62;
    e[3] = @as(i64, @truncate(ce)) & M62;
    d[4] = @intCast(cd >> 62);
    e[4] = @intCast(ce >> 62);
}

inline fn normalize62(r: *Signed62, sign: i64, comptime modinfo: ModInfo) void {
    var r0 = r[0];
    var r1 = r[1];
    var r2 = r[2];
    var r3 = r[3];
    var r4 = r[4];

    const m0 = modinfo.modulus[0];
    const m1 = modinfo.modulus[1];
    const m2 = modinfo.modulus[2];
    const m3 = modinfo.modulus[3];
    const m4 = modinfo.modulus[4];

    // If r < 0, add M so r is in (-M, M).
    var cond_add = r4 >> 63;
    r0 += m0 & cond_add;
    r1 += m1 & cond_add;
    r2 += m2 & cond_add;
    r3 += m3 & cond_add;
    r4 += m4 & cond_add;

    // If sign < 0, negate r.
    const cond_negate = sign >> 63;
    r0 = (r0 ^ cond_negate) - cond_negate;
    r1 = (r1 ^ cond_negate) - cond_negate;
    r2 = (r2 ^ cond_negate) - cond_negate;
    r3 = (r3 ^ cond_negate) - cond_negate;
    r4 = (r4 ^ cond_negate) - cond_negate;

    // Propagate carries so r0..r3 are in [0, 2^62).
    r1 += r0 >> 62;
    r0 &= M62;
    r2 += r1 >> 62;
    r1 &= M62;
    r3 += r2 >> 62;
    r2 &= M62;
    r4 += r3 >> 62;
    r3 &= M62;

    // If r < 0 now, add M once.
    cond_add = r4 >> 63;
    r0 += m0 & cond_add;
    r1 += m1 & cond_add;
    r2 += m2 & cond_add;
    r3 += m3 & cond_add;
    r4 += m4 & cond_add;

    r1 += r0 >> 62;
    r0 &= M62;
    r2 += r1 >> 62;
    r1 &= M62;
    r3 += r2 >> 62;
    r2 &= M62;
    r4 += r3 >> 62;
    r3 &= M62;

    // If still < 0 (possible if original r was in (-2M, -M)), add M once more.
    cond_add = r4 >> 63;
    r0 += m0 & cond_add;
    r1 += m1 & cond_add;
    r2 += m2 & cond_add;
    r3 += m3 & cond_add;
    r4 += m4 & cond_add;

    r1 += r0 >> 62;
    r0 &= M62;
    r2 += r1 >> 62;
    r1 &= M62;
    r3 += r2 >> 62;
    r2 &= M62;
    r4 += r3 >> 62;
    r3 &= M62;

    // If r >= M, subtract M.
    var s0 = r0 - m0;
    var s1 = r1 - m1 + (s0 >> 62);
    s0 &= M62;
    var s2 = r2 - m2 + (s1 >> 62);
    s1 &= M62;
    var s3 = r3 - m3 + (s2 >> 62);
    s2 &= M62;
    const s4 = r4 - m4 + (s3 >> 62);
    s3 &= M62;

    if (s4 >= 0) {
        r.* = .{ s0, s1, s2, s3, s4 };
    } else {
        r.* = .{ r0, r1, r2, r3, r4 };
    }
}

/// Compute `x^{-1} mod M` (variable-time). Returns 0 if `x == 0`.
/// Requires `0 <= x < M` and `gcd(x, M) == 1` when `x != 0`.
pub fn invertModVar(comptime modinfo: ModInfo, x: u256) u256 {
    if (x == 0) return 0;

    var d: Signed62 = .{ 0, 0, 0, 0, 0 };
    var e: Signed62 = .{ 1, 0, 0, 0, 0 };
    var f: Signed62 = modinfo.modulus;
    var g: Signed62 = fromU256(x);
    var eta: i32 = -1;

    while (true) {
        var t: Trans2x2 = undefined;
        eta = divsteps62Var(
            eta,
            @bitCast(f[0]),
            @bitCast(g[0]),
            &t,
        );
        updateDE62(&d, &e, t, modinfo);
        updateFG62(&f, &g, t);
        if (isZero(g)) break;
    }

    normalize62(&d, f[4], modinfo);
    return toU256(d);
}

test "modinv64_var matches secp256k1 P, secp256k1 N, and BN254 P" {
    const SECP_P: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F;
    const SECP_N: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;
    const BN254_P: u256 = 21888242871839275222246405745257275088696311157297823662689037894645226208583;

    const info_secp_p = comptime ModInfo.init(SECP_P);
    const info_secp_n = comptime ModInfo.init(SECP_N);
    const info_bn_p = comptime ModInfo.init(BN254_P);

    const Check = struct {
        fn mulMod(a: u256, b: u256, m: u256) u256 {
            return @intCast((@as(u512, a) * @as(u512, b)) % @as(u512, m));
        }
        fn verify(comptime info: ModInfo, m: u256, x: u256) !void {
            const inv = invertModVar(info, x);
            try std.testing.expect(inv < m);
            try std.testing.expectEqual(@as(u256, 1), mulMod(x, inv, m));
        }
    };

    // Edge cases
    for ([_]u256{ 1, 2, 3, 7, 1 << 62, (1 << 62) - 1, 1 << 128, 1 << 250 }) |v| {
        try Check.verify(info_secp_p, SECP_P, v);
        try Check.verify(info_secp_n, SECP_N, v);
        try Check.verify(info_bn_p, BN254_P, v);
    }
    try Check.verify(info_secp_p, SECP_P, SECP_P - 1);
    try Check.verify(info_secp_n, SECP_N, SECP_N - 1);
    try Check.verify(info_bn_p, BN254_P, BN254_P - 1);

    // 500 PRNG inputs across all three primes
    var prng = std.Random.DefaultPrng.init(0x5a5a_cafe_1234_9999);
    const rng = prng.random();
    for (0..500) |_| {
        const r = rng.int(u256);
        const xp = (r % (SECP_P - 1)) + 1;
        const xn = (r % (SECP_N - 1)) + 1;
        const xb = (r % (BN254_P - 1)) + 1;
        try Check.verify(info_secp_p, SECP_P, xp);
        try Check.verify(info_secp_n, SECP_N, xn);
        try Check.verify(info_bn_p, BN254_P, xb);
    }
}
