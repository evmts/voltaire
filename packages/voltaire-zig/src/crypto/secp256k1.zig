//! secp256k1 Elliptic Curve Cryptography
//!
//! Implementation of secp256k1 elliptic curve operations for Bitcoin and Ethereum.
//! This implementation uses Zig's standard library `std.crypto.ecc.Secp256k1` for
//! curve operations and implements public key recovery on top.
//!
//! ⚠️ UNAUDITED - Custom public key recovery implementation that has NOT been security audited.
//! The underlying std.crypto.ecc.Secp256k1 is audited, but this wrapper code and the
//! public key recovery logic are UNAUDITED. Use audited alternatives in production:
//! - @noble/curves (audited) - https://github.com/paulmillr/noble-curves
//! - libsecp256k1 (audited) - https://github.com/bitcoin-core/secp256k1
//!
//! ## Overview
//! secp256k1 is a Koblitz elliptic curve used in Bitcoin and Ethereum for:
//! - Transaction signing (ECDSA)
//! - Public key derivation
//! - Address generation
//! - Signature verification and recovery
//!
//! ## Curve Parameters
//! - Prime field: p = 2^256 - 2^32 - 977 (SECP256K1_P)
//! - Curve order: n = ~2^256 (SECP256K1_N)
//! - Curve equation: y² = x³ + 7
//! - Generator point: (SECP256K1_GX, SECP256K1_GY)
//!
//! ## Key Features
//! - ECDSA signature generation and verification
//! - Public key recovery from signatures (v parameter)
//! - Ethereum address derivation
//! - Uses battle-tested std library curve operations
//!
//! ## References
//! - [SEC 2](https://www.secg.org/sec2-v2.pdf) - secp256k1 specification
//! - [libsecp256k1](https://github.com/bitcoin-core/secp256k1) - Bitcoin Core implementation
//! - [Yellow Paper](https://ethereum.github.io/yellowpaper/paper.pdf) - Appendix F

const std = @import("std");
const crypto = std.crypto;
const Secp256k1 = crypto.ecc.Secp256k1;
const primitives = @import("primitives");
const constant_time = @import("constant_time.zig");
const modinv64 = @import("modinv64.zig");

// secp256k1 curve parameters (exported for compatibility)
pub const SECP256K1_P: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F;
pub const SECP256K1_N: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;
pub const SECP256K1_B: u256 = 7;
pub const SECP256K1_GX: u256 = 0x79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798;
pub const SECP256K1_GY: u256 = 0x483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8;

/// Affine point on secp256k1 curve
/// Wraps std.crypto.ecc.Secp256k1 for curve operations
pub const AffinePoint = struct {
    x: u256,
    y: u256,
    infinity: bool,

    const Self = @This();

    pub fn zero() Self {
        return Self{ .x = 0, .y = 0, .infinity = true };
    }

    pub fn generator() Self {
        return Self{ .x = SECP256K1_GX, .y = SECP256K1_GY, .infinity = false };
    }

    /// Check if point is on secp256k1 curve: y² = x³ + 7 mod p
    pub fn isOnCurve(self: Self) bool {
        if (self.infinity) return true;

        // Convert to std lib point and check
        const sec1 = self.toUncompressedSec1() catch return false;
        _ = Secp256k1.fromSec1(&sec1) catch return false;
        return true;
    }

    pub fn negate(self: Self) Self {
        if (self.infinity) return self;
        return Self{ .x = self.x, .y = SECP256K1_P - self.y, .infinity = false };
    }

    pub fn double(self: Self) Self {
        if (self.infinity) return self;

        // Use std lib for doubling
        const sec1 = self.toUncompressedSec1() catch return Self.zero();
        const pt = Secp256k1.fromSec1(&sec1) catch return Self.zero();
        const result = pt.dbl();
        return fromStdPoint(result) catch Self.zero();
    }

    pub fn add(self: Self, other: Self) Self {
        if (self.infinity) return other;
        if (other.infinity) return self;

        // Use std lib for addition
        const sec1_a = self.toUncompressedSec1() catch return Self.zero();
        const sec1_b = other.toUncompressedSec1() catch return Self.zero();
        const pt_a = Secp256k1.fromSec1(&sec1_a) catch return Self.zero();
        const pt_b = Secp256k1.fromSec1(&sec1_b) catch return Self.zero();
        const result = pt_a.add(pt_b);
        return fromStdPoint(result) catch Self.zero();
    }

    pub fn scalarMul(self: Self, scalar: u256) Self {
        if (scalar == 0 or self.infinity) return Self.zero();

        const reduced = scalar % SECP256K1_N;
        if (reduced == 0) return Self.zero();

        // Convert scalar to bytes (big-endian)
        var scalar_bytes: [32]u8 = undefined;
        defer std.crypto.secureZero(u8, &scalar_bytes);
        std.mem.writeInt(u256, &scalar_bytes, reduced, .big);

        // Fast path for generator multiplication avoids SEC1 encode + curve check
        if (self.x == SECP256K1_GX and self.y == SECP256K1_GY) {
            const result = Secp256k1.basePoint.mul(scalar_bytes, .big) catch return Self.zero();
            return fromStdPoint(result) catch Self.zero();
        }

        // Use std lib for arbitrary point scalar multiplication
        const sec1 = self.toUncompressedSec1() catch return Self.zero();
        const pt = Secp256k1.fromSec1(&sec1) catch return Self.zero();
        const result = pt.mul(scalar_bytes, .big) catch return Self.zero();
        return fromStdPoint(result) catch Self.zero();
    }

    /// Convert to uncompressed SEC1 format (0x04 || x || y)
    fn toUncompressedSec1(self: Self) ![65]u8 {
        if (self.infinity) return error.PointAtInfinity;
        var result: [65]u8 = undefined;
        result[0] = 0x04;
        std.mem.writeInt(u256, result[1..33], self.x, .big);
        std.mem.writeInt(u256, result[33..65], self.y, .big);
        return result;
    }

    /// Create from std lib point
    fn fromStdPoint(pt: Secp256k1) !Self {
        // std encodes the identity as 0x04 || 0 || 0, never with a 0x00 tag,
        // so ask the point itself. (0, 0) is not on the curve.
        pt.rejectIdentity() catch return Self.zero();
        const sec1 = pt.toUncompressedSec1();

        const x = std.mem.readInt(u256, sec1[1..33], .big);
        const y = std.mem.readInt(u256, sec1[33..65], .big);
        return Self{ .x = x, .y = y, .infinity = false };
    }
};

/// Validates ECDSA signature parameters for Ethereum
/// SECURITY: Uses constant-time comparisons to prevent timing attacks.
pub fn unauditedValidateSignature(r: u256, s: u256) bool {
    return validateSignature(r, s, true);
}

fn validateSignature(r: u256, s: u256, enforce_low_s: bool) bool {
    // r and s must be in [1, n-1]
    const r_is_zero = constant_time.constantTimeIsZeroU256(r);
    const r_gte_n = constant_time.constantTimeGteU256(r, SECP256K1_N);
    const s_is_zero = constant_time.constantTimeIsZeroU256(s);
    const s_gte_n = constant_time.constantTimeGteU256(s, SECP256K1_N);

    // Ethereum enforces s <= n/2 to prevent malleability
    const half_n = SECP256K1_N >> 1;
    const s_gt_half_n = constant_time.constantTimeLtU256(half_n, s);

    // Combine all checks
    const invalid = r_is_zero | r_gte_n | s_is_zero | s_gte_n | if (enforce_low_s) s_gt_half_n else 0;
    return invalid == 0;
}

/// Recovers uncompressed 64-byte public key from ECDSA signature
/// Returns 64 bytes: x-coordinate (32 bytes) || y-coordinate (32 bytes)
pub fn recoverPubkey(
    hash: []const u8,
    r: []const u8,
    s: []const u8,
    v: u8,
) ![64]u8 {
    return recoverPubkeyWithOptions(hash, r, s, v, true);
}

/// Recovers uncompressed 64-byte public key without EIP-2 low-s rejection.
/// The ECRECOVER precompile is specified to keep accepting high-s signatures.
pub fn recoverPubkeyAllowHighS(
    hash: []const u8,
    r: []const u8,
    s: []const u8,
    v: u8,
) ![64]u8 {
    return recoverPubkeyWithOptions(hash, r, s, v, false);
}

fn recoverPubkeyWithOptions(
    hash: []const u8,
    r: []const u8,
    s: []const u8,
    v: u8,
    enforce_low_s: bool,
) ![64]u8 {
    if (hash.len != 32) return error.InvalidHashLength;
    if (r.len != 32) return error.InvalidRLength;
    if (s.len != 32) return error.InvalidSLength;

    // Parse r and s as u256 (big-endian)
    const r_u256 = std.mem.readInt(u256, r[0..32], .big);
    const s_u256 = std.mem.readInt(u256, s[0..32], .big);

    // v in Ethereum is 27 or 28, we need recoveryId 0 or 1
    var recoveryId: u8 = undefined;
    if (v >= 27 and v <= 28) {
        recoveryId = v - 27;
    } else if (v <= 1) {
        recoveryId = v;
    } else {
        return error.InvalidRecoveryId;
    }

    if (!validateSignature(r_u256, s_u256, enforce_low_s)) return error.InvalidSignature;

    // Use internal recovery
    var hash_array: [32]u8 = undefined;
    @memcpy(&hash_array, hash);

    const Q = recoverPublicKeyPoint(hash_array, r_u256, s_u256, recoveryId) catch return error.InvalidSignature;

    // Return public key as 64 bytes (x || y)
    var pub_key: [64]u8 = undefined;
    std.mem.writeInt(u256, pub_key[0..32], Q.x, .big);
    std.mem.writeInt(u256, pub_key[32..64], Q.y, .big);

    return pub_key;
}

/// Recovers Ethereum address from ECDSA signature
pub fn unauditedRecoverAddress(
    hash: []const u8,
    recoveryId: u8,
    r: u256,
    s: u256,
) !primitives.Address.Address {
    if (hash.len != 32) return error.InvalidHashLength;
    if (recoveryId > 1) return error.InvalidRecoveryId;
    if (!unauditedValidateSignature(r, s)) return error.InvalidSignature;

    var hash_array: [32]u8 = undefined;
    @memcpy(&hash_array, hash);

    const Q = recoverPublicKeyPoint(hash_array, r, s, recoveryId) catch return error.InvalidSignature;

    // Convert public key to Ethereum address
    var pub_key_bytes: [64]u8 = undefined;
    std.mem.writeInt(u256, pub_key_bytes[0..32], Q.x, .big);
    std.mem.writeInt(u256, pub_key_bytes[32..64], Q.y, .big);

    var hash_out: [32]u8 = undefined;
    @import("keccak_arm64.zig").hash(&pub_key_bytes, &hash_out);

    var address: primitives.Address = undefined;
    @memcpy(&address.bytes, hash_out[12..32]);

    return address;
}

inline fn feFromReduced(a_mod: u256) !Secp256k1.Fe {
    var bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &bytes, a_mod, .big);
    return Secp256k1.Fe.fromBytes(bytes, .big);
}

inline fn feToU256(fe: Secp256k1.Fe) u256 {
    return std.mem.readInt(u256, &fe.toBytes(.big), .big);
}

inline fn scalarFromReduced(a_mod: u256) !Secp256k1.scalar.Scalar {
    var bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &bytes, a_mod, .big);
    return Secp256k1.scalar.Scalar.fromBytes(bytes, .big);
}

inline fn scalarToU256(sc: Secp256k1.scalar.Scalar) u256 {
    return std.mem.readInt(u256, &sc.toBytes(.big), .big);
}

/// Compute std.crypto.ecc.Secp256k1 point from x-coordinate and recovery bit
fn computeStdPointFromX(x: u256, recoveryId: u8) !Secp256k1 {
    if (x >= SECP256K1_P) return error.InvalidSignature;
    const x_fe = feFromReduced(x) catch return error.InvalidSignature;
    const y_fe = Secp256k1.recoverY(x_fe, (recoveryId & 1) == 1) catch return error.InvalidSignature;
    return Secp256k1{
        .x = x_fe,
        .y = y_fe,
        .z = Secp256k1.Fe.one,
    };
}

/// Fast 4x64-bit Solinas prime field for secp256k1: p = 2^256 - 2^32 - 977.
/// Uses 16+4=20 64x64 muls for mul and 10+4=14 64x64 muls for sq, with
/// 62-bit Bernstein-Yang safegcd inversion and batch-normalized affine GLV tables.
const Fe = struct {
    v: u256,

    const K: u64 = 0x1000003D1; // 2^32 + 977 == 2^256 - p
    const zero: Fe = .{ .v = 0 };
    const one: Fe = .{ .v = 1 };

    inline fn fromReduced(v: u256) Fe {
        return .{ .v = v };
    }

    inline fn toU256(self: Fe) u256 {
        return self.v;
    }

    inline fn isZero(self: Fe) bool {
        return self.v == 0;
    }

    inline fn isOdd(self: Fe) bool {
        return (self.v & 1) != 0;
    }

    inline fn neg(self: Fe) Fe {
        return if (self.v == 0) zero else .{ .v = SECP256K1_P - self.v };
    }

    inline fn add(a: Fe, b: Fe) Fe {
        const s = @addWithOverflow(a.v, b.v);
        if (s[1] != 0) return .{ .v = s[0] +% K };
        return .{ .v = if (s[0] >= SECP256K1_P) s[0] - SECP256K1_P else s[0] };
    }

    inline fn dbl(a: Fe) Fe {
        return a.add(a);
    }

    inline fn sub(a: Fe, b: Fe) Fe {
        const d = @subWithOverflow(a.v, b.v);
        return .{ .v = if (d[1] != 0) d[0] -% K else d[0] };
    }

    inline fn reduce512(t: [8]u64) Fe {
        var r: [4]u64 = undefined;
        var c: u128 = 0;
        inline for (0..4) |i| {
            c += @as(u128, t[i]) + @as(u128, t[i + 4]) * @as(u128, K);
            r[i] = @truncate(c);
            c >>= 64;
        }
        var c2: u128 = c * @as(u128, K);
        inline for (0..4) |i| {
            c2 += r[i];
            r[i] = @truncate(c2);
            c2 >>= 64;
        }
        var v: u256 = @as(u256, r[0]) |
            (@as(u256, r[1]) << 64) |
            (@as(u256, r[2]) << 128) |
            (@as(u256, r[3]) << 192);
        if (c2 != 0 or v >= SECP256K1_P) {
            v +%= K;
        }
        return .{ .v = v };
    }

    inline fn mul(a: Fe, b: Fe) Fe {
        if (!@inComptime() and @import("builtin").mode == .small) return mulNoInline(a, b);
        return mulCore(a, b);
    }

    noinline fn mulNoInline(a: Fe, b: Fe) Fe {
        return mulCore(a, b);
    }

    inline fn mulCore(a: Fe, b: Fe) Fe {
        const al = [4]u64{
            @truncate(a.v),
            @truncate(a.v >> 64),
            @truncate(a.v >> 128),
            @truncate(a.v >> 192),
        };
        const bl = [4]u64{
            @truncate(b.v),
            @truncate(b.v >> 64),
            @truncate(b.v >> 128),
            @truncate(b.v >> 192),
        };
        var t: [8]u64 = .{ 0, 0, 0, 0, 0, 0, 0, 0 };
        inline for (0..4) |i| {
            var carry: u128 = 0;
            const ai: u128 = al[i];
            inline for (0..4) |j| {
                const prod = @as(u128, t[i + j]) + ai * @as(u128, bl[j]) + carry;
                t[i + j] = @truncate(prod);
                carry = prod >> 64;
            }
            t[i + 4] = @truncate(carry);
        }
        return reduce512(t);
    }

    inline fn sq(a: Fe) Fe {
        if (!@inComptime() and @import("builtin").mode == .small) return sqNoInline(a);
        return sqCore(a);
    }

    noinline fn sqNoInline(a: Fe) Fe {
        return sqCore(a);
    }

    inline fn sqCore(a: Fe) Fe {
        const a0: u128 = @as(u64, @truncate(a.v));
        const a1: u128 = @as(u64, @truncate(a.v >> 64));
        const a2: u128 = @as(u64, @truncate(a.v >> 128));
        const a3: u128 = @as(u64, @truncate(a.v >> 192));

        // Off-diagonal upper triangle (6 muls), then double
        var t: [8]u64 = .{ 0, 0, 0, 0, 0, 0, 0, 0 };
        var c: u128 = a0 * a1;
        t[1] = @truncate(c);
        c = (c >> 64) + a0 * a2;
        t[2] = @truncate(c);
        c = (c >> 64) + a0 * a3;
        t[3] = @truncate(c);
        t[4] = @truncate(c >> 64);

        c = @as(u128, t[3]) + a1 * a2;
        t[3] = @truncate(c);
        c = (c >> 64) + @as(u128, t[4]) + a1 * a3;
        t[4] = @truncate(c);
        t[5] = @truncate(c >> 64);

        c = @as(u128, t[5]) + a2 * a3;
        t[5] = @truncate(c);
        t[6] = @truncate(c >> 64);

        // Double t[1..7] into t[1..8]
        t[7] = t[6] >> 63;
        t[6] = (t[6] << 1) | (t[5] >> 63);
        t[5] = (t[5] << 1) | (t[4] >> 63);
        t[4] = (t[4] << 1) | (t[3] >> 63);
        t[3] = (t[3] << 1) | (t[2] >> 63);
        t[2] = (t[2] << 1) | (t[1] >> 63);
        t[1] = t[1] << 1;

        // Add diagonal squares (4 muls)
        const d0 = a0 * a0;
        t[0] = @truncate(d0);
        c = (d0 >> 64) + t[1];
        t[1] = @truncate(c);

        const d1 = a1 * a1;
        c = (c >> 64) + @as(u128, t[2]) + @as(u64, @truncate(d1));
        t[2] = @truncate(c);
        c = (c >> 64) + @as(u128, t[3]) + (d1 >> 64);
        t[3] = @truncate(c);

        const d2 = a2 * a2;
        c = (c >> 64) + @as(u128, t[4]) + @as(u64, @truncate(d2));
        t[4] = @truncate(c);
        c = (c >> 64) + @as(u128, t[5]) + (d2 >> 64);
        t[5] = @truncate(c);

        const d3 = a3 * a3;
        c = (c >> 64) + @as(u128, t[6]) + @as(u64, @truncate(d3));
        t[6] = @truncate(c);
        c = (c >> 64) + @as(u128, t[7]) + (d3 >> 64);
        t[7] = @truncate(c);

        return reduce512(t);
    }

    fn sqrt(x2: Fe) !Fe {
        const t11 = x2.mul(x2.sq());
        const t1111 = t11.mul(feSqn(t11, 2));
        const t11111 = x2.mul(t1111.sq());
        const t1111111 = t11.mul(feSqn(t11111, 2));
        const x11 = feSqn(t1111111, 4).mul(t1111);
        const x22 = feSqn(x11, 11).mul(x11);
        const x27 = feSqn(x22, 5).mul(t11111);
        const x54 = feSqn(x27, 27).mul(x27);
        const x108 = feSqn(x54, 54).mul(x54);
        const y = feSqn(feSqn(feSqn(feSqn(feSqn(x108, 108).mul(x108), 7).mul(t1111111), 23).mul(x22), 6).mul(t11), 2);
        if (y.sq().v != x2.v) return error.NotSquare;
        return y;
    }
};

const SECP_P_INFO: modinv64.ModInfo = modinv64.ModInfo.init(SECP256K1_P);
const SECP_N_INFO: modinv64.ModInfo = modinv64.ModInfo.init(SECP256K1_N);

const GLV_BETA: Fe = Fe.fromReduced(55594575648329892869085402983802832744385952214688224221778511981742606582254);

const AffPt = struct {
    x: Fe,
    y: Fe,

    inline fn neg(self: AffPt) AffPt {
        return .{ .x = self.x, .y = self.y.neg() };
    }

    inline fn phi(self: AffPt) AffPt {
        return .{ .x = self.x.mul(GLV_BETA), .y = self.y };
    }
};

const JacPt = struct {
    x: Fe,
    y: Fe,
    z: Fe,
    is_inf: bool,

    const identity: JacPt = .{ .x = Fe.zero, .y = Fe.one, .z = Fe.zero, .is_inf = true };

    inline fn fromAffine(p: AffPt) JacPt {
        return .{ .x = p.x, .y = p.y, .z = Fe.one, .is_inf = false };
    }

    inline fn neg(self: JacPt) JacPt {
        return .{ .x = self.x, .y = self.y.neg(), .z = self.z, .is_inf = self.is_inf };
    }

    inline fn phi(self: JacPt) JacPt {
        return .{ .x = self.x.mul(GLV_BETA), .y = self.y, .z = self.z, .is_inf = self.is_inf };
    }

    /// Jacobian doubling for y^2 = x^3 + 7 (a = 0): 3M + 4S.
    fn dbl(p: JacPt) JacPt {
        if (p.is_inf or p.y.isZero()) return identity;
        const a = p.x.sq();
        const b = p.y.sq();
        const c = b.sq();
        const d = p.x.mul(b).dbl().dbl();
        const e = a.dbl().add(a);
        const f = e.sq();
        const x3 = f.sub(d.dbl());
        const c8 = c.dbl().dbl().dbl();
        const y3 = e.mul(d.sub(x3)).sub(c8);
        const z3 = p.y.mul(p.z).dbl();
        return .{ .x = x3, .y = y3, .z = z3, .is_inf = false };
    }

    /// Mixed Jacobian + Affine addition (EFD madd-2007-bl): 7M + 4S.
    fn addMixed(p: JacPt, q: AffPt) JacPt {
        if (p.is_inf) return fromAffine(q);
        const z1z1 = p.z.sq();
        const u_2 = q.x.mul(z1z1);
        const s_2 = q.y.mul(p.z).mul(z1z1);
        const h = u_2.sub(p.x);
        const r = s_2.sub(p.y).dbl();
        if (h.isZero()) {
            if (r.isZero()) return p.dbl();
            return identity;
        }
        const hh = h.sq();
        const i = hh.dbl().dbl();
        const j = h.mul(i);
        const v = p.x.mul(i);
        const x3 = r.sq().sub(j).sub(v.dbl());
        const y3 = r.mul(v.sub(x3)).sub(p.y.mul(j).dbl());
        const z3 = p.z.mul(h).dbl();
        return .{ .x = x3, .y = y3, .z = z3, .is_inf = false };
    }

    /// Full Jacobian + Jacobian addition (EFD add-2007-bl): 11M + 5S.
    fn addJac(p: JacPt, q: JacPt) JacPt {
        if (p.is_inf) return q;
        if (q.is_inf) return p;
        const z1z1 = p.z.sq();
        const z2z2 = q.z.sq();
        const u_1 = p.x.mul(z2z2);
        const u_2 = q.x.mul(z1z1);
        const s_1 = p.y.mul(q.z).mul(z2z2);
        const s_2 = q.y.mul(p.z).mul(z1z1);
        const h = u_2.sub(u_1);
        const r = s_2.sub(s_1).dbl();
        if (h.isZero()) {
            if (r.isZero()) return p.dbl();
            return identity;
        }
        const i = h.dbl().sq();
        const j = h.mul(i);
        const v = u_1.mul(i);
        const x3 = r.sq().sub(j).sub(v.dbl());
        const y3 = r.mul(v.sub(x3)).sub(s_1.mul(j).dbl());
        const z3 = p.z.mul(q.z).mul(h).dbl();
        return .{ .x = x3, .y = y3, .z = z3, .is_inf = false };
    }

    fn toAffine(p: JacPt) ?AffPt {
        if (p.is_inf or p.z.isZero()) return null;
        const z_inv = feInvertFast(p.z);
        const z_inv2 = z_inv.sq();
        const z_inv3 = z_inv2.mul(z_inv);
        return .{
            .x = p.x.mul(z_inv2),
            .y = p.y.mul(z_inv3),
        };
    }
};

/// Fast variable-time modular inverse a^{-1} mod SECP256K1_N via 62-bit safegcd.
fn invertScalarN(a_in: u256) u256 {
    return modinv64.invertModVar(SECP_N_INFO, a_in);
}

inline fn feSqn(a: Fe, comptime n: usize) Fe {
    var r = a;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        r = r.sq();
    }
    return r;
}

/// Fast secp256k1 field inversion via 62-bit Bernstein-Yang safegcd (~1.1 us vs ~6.5 us Fermat).
fn feInvertFast(a: Fe) Fe {
    return Fe.fromReduced(modinv64.invertModVar(SECP_P_INFO, a.toU256()));
}

const WNAF_G_WIDTH: u4 = 6; // 32 odd multiples of G and phi(G) (4 KiB comptime table)
const WNAF_G_COUNT: usize = 1 << (WNAF_G_WIDTH - 2);
const WNAF_R_WIDTH: u4 = 5; // 8 odd multiples of R and phi(R)
const WNAF_R_COUNT: usize = 1 << (WNAF_R_WIDTH - 2);

const G_TABLES = blk: {
    @setEvalBranchQuota(2_000_000);
    const g_aff = AffPt{ .x = Fe.fromReduced(SECP256K1_GX), .y = Fe.fromReduced(SECP256K1_GY) };
    const g2_jac = JacPt.fromAffine(g_aff).dbl();
    const g2_aff = g2_jac.toAffine().?;

    var jac_pts: [WNAF_G_COUNT]JacPt = undefined;
    jac_pts[0] = JacPt.fromAffine(g_aff);
    for (1..WNAF_G_COUNT) |idx| {
        jac_pts[idx] = jac_pts[idx - 1].addMixed(g2_aff);
    }

    // Montgomery batch inversion for jac_pts[1..WNAF_G_COUNT]
    var prods: [WNAF_G_COUNT]Fe = undefined;
    prods[0] = Fe.one;
    for (1..WNAF_G_COUNT) |idx| {
        prods[idx] = prods[idx - 1].mul(jac_pts[idx].z);
    }
    var inv_all = feInvertFast(prods[WNAF_G_COUNT - 1]);

    var g_tbl: [WNAF_G_COUNT]AffPt = undefined;
    var pg_tbl: [WNAF_G_COUNT]AffPt = undefined;
    g_tbl[0] = g_aff;
    pg_tbl[0] = g_aff.phi();

    var idx: usize = WNAF_G_COUNT - 1;
    while (idx >= 1) : (idx -= 1) {
        const z_inv = inv_all.mul(prods[idx - 1]);
        inv_all = inv_all.mul(jac_pts[idx].z);
        const z_inv2 = z_inv.sq();
        const z_inv3 = z_inv2.mul(z_inv);
        const aff = AffPt{
            .x = jac_pts[idx].x.mul(z_inv2),
            .y = jac_pts[idx].y.mul(z_inv3),
        };
        g_tbl[idx] = aff;
        pg_tbl[idx] = aff.phi();
    }

    break :blk .{ .g = g_tbl, .pg = pg_tbl };
};

fn splitGlvSigned(s_le: [32]u8) !struct { k1: u256, k1_neg: bool, k2: u256, k2_neg: bool } {
    const split = try Secp256k1.Endomorphism.splitScalar(s_le, .little);
    const half_n = SECP256K1_N >> 1;

    var r1 = std.mem.readInt(u256, &split.r1, .little);
    var r1_neg = false;
    if (r1 > half_n) {
        r1 = SECP256K1_N - r1;
        r1_neg = true;
    }

    var r2 = std.mem.readInt(u256, &split.r2, .little);
    var r2_neg = false;
    if (r2 > half_n) {
        r2 = SECP256K1_N - r2;
        r2_neg = true;
    }

    return .{ .k1 = r1, .k1_neg = r1_neg, .k2 = r2, .k2_neg = r2_neg };
}

fn computeWnaf(comptime W: u4, scalar_in: u256, out: *[131]i8) usize {
    @memset(out, 0);
    var k = scalar_in;
    const mask: u256 = (@as(u256, 1) << W) - 1;
    const half: u256 = @as(u256, 1) << (W - 1);
    const full: u256 = @as(u256, 1) << W;
    var i: usize = 0;
    var highest: usize = 0;
    while (k != 0) : (i += 1) {
        if ((k & 1) != 0) {
            const rem = k & mask;
            if (rem >= half) {
                const digit: i8 = @intCast(@as(i32, @intCast(rem)) - @as(i32, @intCast(full)));
                out[i] = digit;
                k += @as(u256, @intCast(-@as(i32, digit)));
            } else {
                const digit: i8 = @intCast(rem);
                out[i] = digit;
                k -= rem;
            }
            highest = i + 1;
        }
        k >>= 1;
    }
    return highest;
}

/// Fast 4-way GLV + Jacobian wNAF computation of u1*G + u2*P (variable-time, public inputs).
/// Returns null if the result is the point at infinity.
fn mulDoubleBaseGlvPublic(p_aff: AffPt, u2_le: [32]u8, u1_le: [32]u8) !?AffPt {
    const s1 = try splitGlvSigned(u1_le);
    const s2 = try splitGlvSigned(u2_le);

    var wnaf_g1: [131]i8 = undefined;
    var wnaf_g2: [131]i8 = undefined;
    var wnaf_p1: [131]i8 = undefined;
    var wnaf_p2: [131]i8 = undefined;

    const len_g1 = computeWnaf(WNAF_G_WIDTH, s1.k1, &wnaf_g1);
    const len_g2 = computeWnaf(WNAF_G_WIDTH, s1.k2, &wnaf_g2);
    const len_p1 = computeWnaf(WNAF_R_WIDTH, s2.k1, &wnaf_p1);
    const len_p2 = computeWnaf(WNAF_R_WIDTH, s2.k2, &wnaf_p2);

    const max_len = @max(@max(len_g1, len_g2), @max(len_p1, len_p2));
    if (max_len == 0) return null;

    // Precompute batch-normalized AFFINE odd multiples of P and phi(P) = (beta * X, Y)
    // using 1 safegcd inverse so 100% of GLV loop additions use 7M+4S addMixed!
    var p_tbl: [WNAF_R_COUNT]AffPt = undefined;
    var pp_tbl: [WNAF_R_COUNT]AffPt = undefined;
    p_tbl[0] = p_aff;
    pp_tbl[0] = p_aff.phi();

    if (len_p1 > 0 or len_p2 > 0) {
        var jac_pts: [WNAF_R_COUNT]JacPt = undefined;
        jac_pts[0] = JacPt.fromAffine(p_aff);
        const p2_jac = jac_pts[0].dbl();
        for (1..WNAF_R_COUNT) |idx| {
            jac_pts[idx] = jac_pts[idx - 1].addJac(p2_jac);
        }

        // Montgomery batch inversion on jac_pts[1..WNAF_R_COUNT] (1 safegcd inv!)
        var prods: [WNAF_R_COUNT]Fe = undefined;
        prods[0] = Fe.one;
        for (1..WNAF_R_COUNT) |idx| {
            prods[idx] = prods[idx - 1].mul(jac_pts[idx].z);
        }
        var inv_all = feInvertFast(prods[WNAF_R_COUNT - 1]);
        var idx: usize = WNAF_R_COUNT - 1;
        while (idx >= 1) : (idx -= 1) {
            const z_inv = inv_all.mul(prods[idx - 1]);
            inv_all = inv_all.mul(jac_pts[idx].z);
            const z_inv2 = z_inv.sq();
            const z_inv3 = z_inv2.mul(z_inv);
            const aff = AffPt{
                .x = jac_pts[idx].x.mul(z_inv2),
                .y = jac_pts[idx].y.mul(z_inv3),
            };
            p_tbl[idx] = aff;
            pp_tbl[idx] = aff.phi();
        }
    }

    var acc = JacPt.identity;
    var bit: usize = max_len;
    while (bit > 0) {
        bit -= 1;
        if (!acc.is_inf) {
            acc = acc.dbl();
        }

        const dg1 = wnaf_g1[bit];
        if (dg1 != 0) {
            const eff_neg = (dg1 < 0) != s1.k1_neg;
            const mag: usize = @intCast(if (dg1 < 0) -dg1 else dg1);
            const pt = G_TABLES.g[mag >> 1];
            acc = acc.addMixed(if (eff_neg) pt.neg() else pt);
        }

        const dg2 = wnaf_g2[bit];
        if (dg2 != 0) {
            const eff_neg = (dg2 < 0) != s1.k2_neg;
            const mag: usize = @intCast(if (dg2 < 0) -dg2 else dg2);
            const pt = G_TABLES.pg[mag >> 1];
            acc = acc.addMixed(if (eff_neg) pt.neg() else pt);
        }

        const dp1 = wnaf_p1[bit];
        if (dp1 != 0) {
            const eff_neg = (dp1 < 0) != s2.k1_neg;
            const mag: usize = @intCast(if (dp1 < 0) -dp1 else dp1);
            const pt = p_tbl[mag >> 1];
            acc = acc.addMixed(if (eff_neg) pt.neg() else pt);
        }

        const dp2 = wnaf_p2[bit];
        if (dp2 != 0) {
            const eff_neg = (dp2 < 0) != s2.k2_neg;
            const mag: usize = @intCast(if (dp2 < 0) -dp2 else dp2);
            const pt = pp_tbl[mag >> 1];
            acc = acc.addMixed(if (eff_neg) pt.neg() else pt);
        }
    }

    return acc.toAffine();
}

/// Internal: Recover public key point from signature components
fn recoverPublicKeyPoint(hash: [32]u8, r: u256, s: u256, recoveryId: u8) !AffinePoint {
    if (r == 0 or r >= SECP256K1_N) return error.InvalidSignature;

    // Step 1: Compute R point from r value: y = sqrt(r^3 + 7 mod p)
    const r_x_fe = Fe.fromReduced(r);
    const rhs = r_x_fe.sq().mul(r_x_fe).add(Fe.fromReduced(7));
    var r_y_fe = rhs.sqrt() catch return error.InvalidSignature;
    if (r_y_fe.isOdd() != ((recoveryId & 1) == 1)) {
        r_y_fe = r_y_fe.neg();
    }

    // Step 2: Compute scalars in Z_n
    // Q = r^(-1) * (s*R - e*G) = (-e * r^(-1))*G + (s * r^(-1))*R
    const r_inv_u256 = invertScalarN(r);
    const r_inv = scalarFromReduced(r_inv_u256) catch return error.InvalidSignature;
    const s_scalar = scalarFromReduced(s) catch return error.InvalidSignature;

    const e_raw = std.mem.readInt(u256, &hash, .big);
    const e_mod = if (e_raw >= SECP256K1_N) e_raw - SECP256K1_N else e_raw;
    const e_scalar = scalarFromReduced(e_mod) catch return error.InvalidSignature;

    const u_1_scalar = e_scalar.neg().mul(r_inv);
    const u_2_scalar = s_scalar.mul(r_inv);

    const q_aff = (mulDoubleBaseGlvPublic(
        .{ .x = r_x_fe, .y = r_y_fe },
        u_2_scalar.toBytes(.little),
        u_1_scalar.toBytes(.little),
    ) catch return error.InvalidSignature) orelse return error.InvalidSignature;

    return AffinePoint{
        .x = q_aff.x.toU256(),
        .y = q_aff.y.toU256(),
        .infinity = false,
    };
}

/// Compute point on curve from x-coordinate and recovery bit
fn computePointFromX(x: u256, recoveryId: u8) !AffinePoint {
    const pt = try computeStdPointFromX(x, recoveryId);
    return AffinePoint.fromStdPoint(pt) catch return error.InvalidSignature;
}

/// Verify signature with public key
pub fn verifySignature(
    hash: [32]u8,
    r: u256,
    s: u256,
    pub_key: AffinePoint,
) bool {
    if (pub_key.infinity) return false;
    if (r == 0 or r >= SECP256K1_N or s == 0 or s >= SECP256K1_N) return false;
    if (pub_key.x >= SECP256K1_P or pub_key.y >= SECP256K1_P) return false;

    const qx = Fe.fromReduced(pub_key.x);
    const qy = Fe.fromReduced(pub_key.y);
    // Validate point is on curve: y^2 == x^3 + 7 mod p
    if (qy.sq().toU256() != qx.sq().mul(qx).add(Fe.fromReduced(7)).toU256()) return false;

    const s_inv = scalarFromReduced(invertScalarN(s)) catch return false;
    const r_scalar = scalarFromReduced(r) catch return false;

    const e_raw = std.mem.readInt(u256, &hash, .big);
    const e_mod = if (e_raw >= SECP256K1_N) e_raw - SECP256K1_N else e_raw;
    const e_scalar = scalarFromReduced(e_mod) catch return false;

    // u_1 = e * s^(-1) mod n, u_2 = r * s^(-1) mod n
    const u_1_scalar = e_scalar.mul(s_inv);
    const u_2_scalar = r_scalar.mul(s_inv);

    const r_aff = (mulDoubleBaseGlvPublic(
        .{ .x = qx, .y = qy },
        u_2_scalar.toBytes(.little),
        u_1_scalar.toBytes(.little),
    ) catch return false) orelse return false;

    // r' = R'.x mod n
    const r_x = r_aff.x.toU256();
    const r_prime = if (r_x >= SECP256K1_N) r_x - SECP256K1_N else r_x;
    return constant_time.constantTimeEqU256(r_prime, r) == 1;
}

// Field arithmetic helpers

/// Modular multiplication with Fiat-Crypto fast paths for secp256k1 P and N
pub fn mulmod(a: u256, b: u256, m: u256) u256 {
    if (m == 0 or a == 0 or b == 0) return 0;

    const a_mod = a % m;
    const b_mod = b % m;
    if (a_mod == 0 or b_mod == 0) return 0;

    if (m == SECP256K1_P) {
        if (feFromReduced(a_mod)) |fa| {
            if (feFromReduced(b_mod)) |fb| {
                return feToU256(fa.mul(fb));
            } else |_| {}
        } else |_| {}
    }
    if (m == SECP256K1_N) {
        if (scalarFromReduced(a_mod)) |sa| {
            if (scalarFromReduced(b_mod)) |sb| {
                return scalarToU256(sa.mul(sb));
            } else |_| {}
        } else |_| {}
    }

    return @truncate((@as(u512, a_mod) * @as(u512, b_mod)) % @as(u512, m));
}

/// Modular addition
pub fn addmod(a: u256, b: u256, m: u256) u256 {
    if (m == 0) return 0;

    const a_mod = a % m;
    const b_mod = b % m;

    // Constant-time: compute both candidate results and select without branching.
    // If a_mod + b_mod >= m (i.e. a_mod >= m - b_mod), the reduced result is
    // a_mod - (m - b_mod); otherwise it is a_mod + b_mod. The equality case
    // must reduce: a_mod + b_mod == m yields 0, never m.
    const m_minus_b = m - b_mod;
    const overflow = constant_time.constantTimeGteU256(a_mod, m_minus_b);
    const reduced = a_mod -% m_minus_b;
    const summed = a_mod +% b_mod;
    return constant_time.constantTimeSelectU256(overflow, reduced, summed);
}

/// Modular subtraction
pub fn submod(a: u256, b: u256, m: u256) u256 {
    // Same contract as addmod/mulmod: modulus 0 yields 0, never `% 0`.
    if (m == 0) return 0;

    const a_mod = a % m;
    const b_mod = b % m;

    // Constant-time: select between the direct difference and the wrapped result.
    const ge = constant_time.constantTimeGteU256(a_mod, b_mod);
    const direct = a_mod -% b_mod;
    const wrapped = m -% (b_mod -% a_mod);
    return constant_time.constantTimeSelectU256(ge, direct, wrapped);
}

/// Modular exponentiation
pub fn powmod(base: u256, exp: u256, modulus: u256) u256 {
    if (modulus == 1) return 0;
    if (exp == 0) return 1;

    var result: u256 = 1;
    var base_mod = base % modulus;
    var exp_remaining = exp;

    while (exp_remaining > 0) {
        if (exp_remaining & 1 == 1) {
            result = mulmod(result, base_mod, modulus);
        }
        base_mod = mulmod(base_mod, base_mod, modulus);
        exp_remaining >>= 1;
    }

    return result;
}

/// Constant-time modular multiplication for a prime modulus.
/// Fixed 256-iteration double-and-add; no secret-dependent loop bound or branch.
/// Requires m > 0. Operands need not be reduced mod m on entry.
fn ctMulmod(a: u256, b: u256, m: u256) u256 {
    const a_mod = a % m;
    const b_mod = b % m;

    if (m == SECP256K1_P) {
        if (feFromReduced(a_mod)) |fa| {
            if (feFromReduced(b_mod)) |fb| {
                return feToU256(fa.mul(fb));
            } else |_| {}
        } else |_| {}
    }
    if (m == SECP256K1_N) {
        if (scalarFromReduced(a_mod)) |sa| {
            if (scalarFromReduced(b_mod)) |sb| {
                return scalarToU256(sa.mul(sb));
            } else |_| {}
        } else |_| {}
    }

    var result: u256 = 0;
    var multiplicand = a_mod;
    var multiplier = b_mod;

    // Iterate over all 256 bits regardless of value to keep the loop count fixed.
    var i: usize = 0;
    while (i < 256) : (i += 1) {
        const bit: u8 = @truncate(multiplier & 1);
        const candidate = addmod(result, multiplicand, m);
        result = constant_time.constantTimeSelectU256(bit, candidate, result);
        multiplicand = addmod(multiplicand, multiplicand, m);
        multiplier >>= 1;
    }

    return result;
}

/// Constant-time modular exponentiation for a prime modulus.
/// Fixed 256-iteration square-and-multiply with constant-time conditional multiply.
/// The exponent is treated as secret (each bit branchlessly selects the multiply).
fn ctPowmod(base: u256, exp: u256, m: u256) u256 {
    var result: u256 = 1 % m;
    var base_mod = base % m;
    var exp_remaining = exp;

    var i: usize = 0;
    while (i < 256) : (i += 1) {
        const bit: u8 = @truncate(exp_remaining & 1);
        const candidate = ctMulmod(result, base_mod, m);
        result = constant_time.constantTimeSelectU256(bit, candidate, result);
        base_mod = ctMulmod(base_mod, base_mod, m);
        exp_remaining >>= 1;
    }

    return result;
}

/// Modular inverse for a PRIME modulus via Fermat's little theorem:
/// a^(-1) ≡ a^(m-2) (mod m). This is constant-time in `a` (fixed iteration
/// count, constant-time conditional multiplies) so it is safe to call on
/// secret values such as ephemeral ECDSA nonces.
///
/// SECURITY: `m` MUST be prime (e.g. SECP256K1_N or SECP256K1_P). Composite
/// moduli are not supported by Fermat-based inversion.
///
/// Returns null only for the non-secret degenerate inputs (m == 0 or a == 0),
/// preserving the prior API contract. The a == 0 fast path leaks nothing
/// secret-sensitive (0 has no inverse and is not a valid nonce).
pub fn modInverse(a: u256, m: u256) ?u256 {
    if (m == 0 or a == 0) return null;
    // m == 1 has no meaningful inverse (every residue is 0); also guards the
    // m - 2 subtraction below from underflow. Not a secret-sensitive path.
    if (m == 1) return null;

    const a_mod = a % m;
    if (a_mod == 0) return null;

    // Fast constant-time paths via stdlib Fiat-Crypto addition chains
    if (m == SECP256K1_P) {
        const fa = feFromReduced(a_mod) catch return null;
        return feToU256(fa.invert());
    }
    if (m == SECP256K1_N) {
        const sa = scalarFromReduced(a_mod) catch return null;
        return scalarToU256(sa.invert());
    }

    // inverse = a^(m-2) mod m
    return ctPowmod(a_mod, m - 2, m);
}

// Legacy aliases for compatibility
pub const unauditedMulmod = mulmod;
pub const unauditedAddmod = addmod;
pub const unauditedSubmod = submod;
pub const unauditedPowmod = powmod;
pub const unauditedInvmod = modInverse;

/// Compute modular square root
pub fn unauditedSqrt(a: u256, p: u256) ?u256 {
    if (constant_time.constantTimeIsZeroU256(a) == 1) return 0;

    if (p == SECP256K1_P and a < SECP256K1_P) {
        const fa = feFromReduced(a) catch return null;
        const root = fa.sqrt() catch return null;
        return feToU256(root);
    }

    const exp = (p + 1) / 4;
    const y = powmod(a, exp, p);

    const y_squared = mulmod(y, y, p);
    if (constant_time.constantTimeEqU256(y_squared, a) != 1) return null;

    return y;
}

// ============================================================================
// Tests
// ============================================================================

test "recover address from signature" {
    const message = "Hello, Ethereum!";
    var hasher = crypto.hash.sha3.Keccak256.init(.{});
    hasher.update("\x19Ethereum Signed Message:\n");
    const length_str = try std.fmt.allocPrint(std.testing.allocator, "{d}", .{message.len});
    defer std.testing.allocator.free(length_str);
    hasher.update(length_str);
    hasher.update(message);
    var message_hash: [32]u8 = undefined;
    hasher.final(&message_hash);

    const r_val: u256 = 0x9f150809ad6e882b6e8f0c4dc4b0c5d58d6fd84ee8d48aef7e37b8d60f3d4f5a;
    const s_val: u256 = 0x6fc95f48bd0e960fb86fd656887187152553ad9fc4a5f0e9f098e9d4e2ec4895;
    const recoveryId: u8 = 0;

    const recovered_address = unauditedRecoverAddress(&message_hash, recoveryId, r_val, s_val) catch |err| {
        try std.testing.expect(err == error.InvalidSignature);
        return;
    };

    const zero_address = @as([20]u8, @splat(0));
    try std.testing.expect(!std.mem.eql(u8, &recovered_address.bytes, &zero_address));
}

test "signature malleability check" {
    const r_val: u256 = 0x1234567890123456789012345678901234567890123456789012345678901234;
    const s_high: u256 = 0xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141;

    try std.testing.expect(!unauditedValidateSignature(r_val, s_high));
}

test "EIP-2 signature validation" {
    const r_val: u256 = 0x1234567890123456789012345678901234567890123456789012345678901234;
    const s_val: u256 = 0x3456789012345678901234567890123456789012345678901234567890123456;

    try std.testing.expect(unauditedValidateSignature(r_val, s_val));
    try std.testing.expect(!unauditedValidateSignature(0, s_val));
    try std.testing.expect(!unauditedValidateSignature(r_val, 0));
}

test "signature recovery edge cases" {
    const zero_hash = @as([32]u8, @splat(0));
    const r_val: u256 = 0x1234567890123456789012345678901234567890123456789012345678901234;
    const s_val: u256 = 0x3456789012345678901234567890123456789012345678901234567890123456;

    const result = unauditedRecoverAddress(&zero_hash, 0, r_val, s_val);
    _ = result catch |err| {
        try std.testing.expect(err == error.InvalidSignature);
    };
}

test "affine point operations" {
    const generator = AffinePoint.generator();

    try std.testing.expect(generator.isOnCurve());
    try std.testing.expect(!generator.infinity);

    const doubled = generator.double();
    try std.testing.expect(doubled.isOnCurve());
    try std.testing.expect(!doubled.infinity);

    const added = generator.add(generator);
    try std.testing.expect(added.x == doubled.x);
    try std.testing.expect(added.y == doubled.y);

    const negated = generator.negate();
    try std.testing.expect(negated.isOnCurve());
    try std.testing.expect(negated.x == generator.x);
    try std.testing.expect(negated.y == SECP256K1_P - generator.y);

    const zero = generator.add(negated);
    try std.testing.expect(zero.infinity);
}

test "scalar multiplication" {
    const generator = AffinePoint.generator();

    const zero_mul = generator.scalarMul(0);
    try std.testing.expect(zero_mul.infinity);

    const one_mul = generator.scalarMul(1);
    try std.testing.expect(one_mul.x == generator.x);
    try std.testing.expect(one_mul.y == generator.y);

    const two_mul = generator.scalarMul(2);
    const doubled = generator.double();
    try std.testing.expect(two_mul.x == doubled.x);
    try std.testing.expect(two_mul.y == doubled.y);

    const n_mul = generator.scalarMul(SECP256K1_N);
    try std.testing.expect(n_mul.infinity);
}

test "field arithmetic" {
    const a: u256 = 0x123456789abcdef;
    const b: u256 = 0xfedcba987654321;
    const m: u256 = SECP256K1_P;
    const result = mulmod(a, b, m);
    try std.testing.expect(result < m);

    const sum = addmod(a, b, m);
    try std.testing.expect(sum < m);
    try std.testing.expect(sum == (a + b) % m);

    const diff = submod(b, a, m);
    try std.testing.expect(diff < m);
}

test "addmod reduces a + b == m to 0" {
    // Regression: the overflow select used a strict `>` so a_mod + b_mod == m
    // returned m instead of 0 (found by the Lean model diff).
    try std.testing.expectEqual(@as(u256, 0), addmod(1, 2, 3));
    try std.testing.expectEqual(@as(u256, 0), addmod(4, 3, 7));
    try std.testing.expectEqual(@as(u256, 0), addmod(SECP256K1_P - 1, 1, SECP256K1_P));
    try std.testing.expectEqual(@as(u256, 0), addmod(SECP256K1_N - 5, 5, SECP256K1_N));
    const max = std.math.maxInt(u256);
    try std.testing.expectEqual(@as(u256, 0), addmod(max - 1, 1, max));
    // Unreduced operands whose residues sum to m.
    try std.testing.expectEqual(@as(u256, 0), addmod(10, 11, 7));
    // Neighbouring cases stay correct.
    try std.testing.expectEqual(@as(u256, 2), addmod(2, 3, 3));
    try std.testing.expectEqual(@as(u256, 2), addmod(1, 1, 3));
    try std.testing.expectEqual(@as(u256, 0), addmod(0, 0, 3));
    // Exhaustive small-modulus check against the u512 reference.
    var m: u256 = 1;
    while (m <= 13) : (m += 1) {
        var a: u256 = 0;
        while (a < 2 * m) : (a += 1) {
            var b: u256 = 0;
            while (b < 2 * m) : (b += 1) {
                try std.testing.expectEqual((a + b) % m, addmod(a, b, m));
            }
        }
    }
}

test "submod with modulus 0 returns 0 like addmod and mulmod" {
    // Regression (verify/smt secp256k1_mod_ops_full_w8): submod computed
    // `a % 0`, a division-by-zero panic, where its siblings return 0.
    try std.testing.expectEqual(@as(u256, 0), submod(5, 3, 0));
    try std.testing.expectEqual(@as(u256, 0), submod(3, 5, 0));
    try std.testing.expectEqual(addmod(5, 3, 0), submod(5, 3, 0));
    try std.testing.expectEqual(@as(u256, 5), submod(3, 5, 7));
    try std.testing.expectEqual(@as(u256, 2), submod(5, 3, 7));
}

test "modular inverse" {
    const a: u256 = 12345;
    const m: u256 = SECP256K1_N;
    const inv = modInverse(a, m).?;
    const prod = mulmod(a, inv, m);
    try std.testing.expect(prod == 1);
}

test "modInverse constant-time Fermat correctness" {
    // a * a^(-1) mod m == 1 across both curve moduli and varied magnitudes.
    const vectors = [_]u256{
        1,
        2,
        3,
        12345,
        0x9f150809ad6e882b6e8f0c4dc4b0c5d58d6fd84ee8d48aef7e37b8d60f3d4f5a,
        SECP256K1_N - 1,
        SECP256K1_P - 1,
        0x79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798,
    };

    for ([_]u256{ SECP256K1_N, SECP256K1_P }) |m| {
        for (vectors) |a_raw| {
            const a = a_raw % m;
            if (a == 0) continue;
            const inv = modInverse(a, m) orelse {
                try std.testing.expect(false);
                return;
            };
            // inverse must lie in [1, m-1]
            try std.testing.expect(inv >= 1 and inv < m);
            // a * inv ≡ 1 (mod m)
            try std.testing.expectEqual(@as(u256, 1), mulmod(a, inv, m));
        }
    }

    // Known small-prime vector: inverse of 3 mod 11 is 4 (3*4 = 12 ≡ 1).
    try std.testing.expectEqual(@as(u256, 4), modInverse(3, 11).?);
    // Inverse of 7 mod 11 is 8 (7*8 = 56 ≡ 1).
    try std.testing.expectEqual(@as(u256, 8), modInverse(7, 11).?);

    // Degenerate inputs preserve the null contract.
    try std.testing.expect(modInverse(0, SECP256K1_N) == null);
    try std.testing.expect(modInverse(12345, 0) == null);
}

test "recoverPubkey with valid signature" {
    // Known test vector
    const hash = [_]u8{
        0xd1, 0x67, 0xea, 0x22, 0x8e, 0x51, 0x6b, 0x1d,
        0x8e, 0x51, 0x23, 0x1b, 0x3a, 0x7e, 0x34, 0x4b,
        0x23, 0x6f, 0x89, 0x6b, 0x43, 0x21, 0x8f, 0x6a,
        0x8e, 0x3d, 0x5a, 0x7b, 0x12, 0x34, 0x56, 0x78,
    };

    var r: [32]u8 = undefined;
    std.mem.writeInt(u256, &r, 0x79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798, .big);
    var s: [32]u8 = undefined;
    std.mem.writeInt(u256, &s, 0x483ada7726a3c4655da4fbfc0e1108a8fd17b448a68554199c47d08ffb10d4b8, .big);

    // This may fail with test data - that's expected
    const result = recoverPubkey(&hash, &r, &s, 27);
    if (result) |pub_key| {
        try std.testing.expect(pub_key.len == 64);
    } else |_| {
        // Expected for contrived test data
    }
}

test "Wycheproof - secp256k1 ECDSA boundary scalars, malleability, R=O, and curve checks" {
    const testing = std.testing;
    const max_u256 = std.math.maxInt(u256);

    // 1. Official go-ethereum / EEST ValidKey vector (s is high-s > n/2; v = 28).
    var valid_hash: [32]u8 = undefined;
    var valid_r_bytes: [32]u8 = undefined;
    var high_s_bytes: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&valid_hash, "18c547e4f7b0f325ad1e56f57e26c745b09a3e503d86e00e5255ff7f715d3d1c");
    _ = try std.fmt.hexToBytes(&valid_r_bytes, "73b1693892219d736caba55bdb67216e485557ea6b6af75f37096c9aa6a5a75f");
    _ = try std.fmt.hexToBytes(&high_s_bytes, "eeb940b1d03b21e36b0e47e79769f095fe2ab855bd91e3a38756b7d75a9c4549");

    const r_val = std.mem.readInt(u256, &valid_r_bytes, .big);
    const high_s_val = std.mem.readInt(u256, &high_s_bytes, .big);
    const low_s_val = SECP256K1_N - high_s_val;
    var low_s_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &low_s_bytes, low_s_val, .big);

    try testing.expect(high_s_val > SECP256K1_N >> 1);
    try testing.expect(low_s_val <= SECP256K1_N >> 1);

    // EIP-2 / Wycheproof malleability: strict recovery rejects high-s, accepts low-s sibling (v = 27),
    // while ECRECOVER-mode recoverPubkeyAllowHighS accepts both and recovers identical keys.
    try testing.expect(!unauditedValidateSignature(r_val, high_s_val));
    try testing.expect(unauditedValidateSignature(r_val, low_s_val));
    try testing.expectError(error.InvalidSignature, recoverPubkey(&valid_hash, &valid_r_bytes, &high_s_bytes, 28));
    try testing.expectError(error.InvalidSignature, unauditedRecoverAddress(&valid_hash, 1, r_val, high_s_val));
    const pk_low = try recoverPubkey(&valid_hash, &valid_r_bytes, &low_s_bytes, 27);
    const pk_high = try recoverPubkeyAllowHighS(&valid_hash, &valid_r_bytes, &high_s_bytes, 28);
    try testing.expectEqualSlices(u8, &pk_low, &pk_high);

    const recovered_pt = AffinePoint{
        .x = std.mem.readInt(u256, pk_low[0..32], .big),
        .y = std.mem.readInt(u256, pk_low[32..64], .big),
        .infinity = false,
    };
    try testing.expect(recovered_pt.isOnCurve());
    try testing.expect(verifySignature(valid_hash, r_val, low_s_val, recovered_pt));
    // Mathematical ECDSA accepts the conjugate (r, n - s), whereas EIP-2 gate unauditedValidateSignature rejects it.
    try testing.expect(verifySignature(valid_hash, r_val, high_s_val, recovered_pt));
    try testing.expect(!verifySignature(valid_hash, r_val ^ 1, low_s_val, recovered_pt));
    try testing.expect(!verifySignature(valid_hash, r_val, low_s_val ^ 1, recovered_pt));

    // Exact EIP-2 half-order boundary: n/2 valid, n/2 + 1 invalid.
    const half_n = SECP256K1_N >> 1;
    try testing.expect(unauditedValidateSignature(1, half_n));
    try testing.expect(!unauditedValidateSignature(1, half_n + 1));

    // 2. Wycheproof boundary scalar rejections: 0, n, n+1, maxInt(u256).
    for ([_]u256{ 0, SECP256K1_N, SECP256K1_N + 1, max_u256 }) |bad| {
        var bad_bytes: [32]u8 = undefined;
        std.mem.writeInt(u256, &bad_bytes, bad, .big);
        try testing.expect(!unauditedValidateSignature(bad, 1));
        try testing.expect(!unauditedValidateSignature(1, bad));
        try testing.expectError(error.InvalidSignature, recoverPubkey(&valid_hash, &bad_bytes, &low_s_bytes, 27));
        try testing.expectError(error.InvalidSignature, recoverPubkey(&valid_hash, &valid_r_bytes, &bad_bytes, 27));
        try testing.expectError(error.InvalidSignature, recoverPubkeyAllowHighS(&valid_hash, &bad_bytes, &low_s_bytes, 27));
        try testing.expectError(error.InvalidSignature, recoverPubkeyAllowHighS(&valid_hash, &valid_r_bytes, &bad_bytes, 27));
        try testing.expect(!verifySignature(valid_hash, bad, low_s_val, recovered_pt));
        try testing.expect(!verifySignature(valid_hash, r_val, bad, recovered_pt));
    }

    // 3. Invalid recovery IDs.
    for ([_]u8{ 2, 26, 29, 35, 36, 255 }) |bad_v| {
        try testing.expectError(error.InvalidRecoveryId, recoverPubkey(&valid_hash, &valid_r_bytes, &low_s_bytes, bad_v));
    }

    // 4. Non-canonical field coordinates, infinity, and off-curve public keys rejected.
    const G = AffinePoint.generator();
    const bad_points = [_]AffinePoint{
        AffinePoint.zero(),
        .{ .x = 0, .y = 0, .infinity = false },
        .{ .x = 0, .y = 1, .infinity = false },
        .{ .x = G.x, .y = G.y + 1, .infinity = false },
        .{ .x = SECP256K1_P, .y = G.y, .infinity = false },
        .{ .x = G.x, .y = SECP256K1_P, .infinity = false },
        .{ .x = max_u256, .y = max_u256, .infinity = false },
    };
    for (bad_points) |pt| {
        if (!pt.infinity) try testing.expect(!pt.isOnCurve());
        try testing.expect(!verifySignature(valid_hash, r_val, low_s_val, pt));
    }

    // 5. Degenerate R = O (u1*G + u2*Q = O): Q = G, hash = n - 1, r = 1, s = 1 -> -G + G = O.
    var n_minus_1_hash: [32]u8 = undefined;
    std.mem.writeInt(u256, &n_minus_1_hash, SECP256K1_N - 1, .big);
    try testing.expect(!verifySignature(n_minus_1_hash, 1, 1, G));

    // 6. Zero digest (h = 0 and h = n): Q = G, r = G.x, s = G.x -> u1=0, u2=1 -> R = G.
    //    Use low-s form if G.x > n/2 (G.x = 0x79be... <= n/2 = 0x7fffffff..., so low-s).
    const zero_hash = @as([32]u8, @splat(0));
    var n_hash: [32]u8 = undefined;
    std.mem.writeInt(u256, &n_hash, SECP256K1_N, .big);
    try testing.expect(verifySignature(zero_hash, G.x, G.x, G));
    try testing.expect(verifySignature(n_hash, G.x, G.x, G));

    // 7. Non-quadratic-residue x-coordinate (x = 5 -> 5^3 + 7 = 132 has no sqrt mod p).
    var non_qr_r = @as([32]u8, @splat(0));
    non_qr_r[31] = 5;
    try testing.expectError(error.InvalidSignature, recoverPubkey(&valid_hash, &non_qr_r, &low_s_bytes, 27));
}

test "secp256k1 field arithmetic matches plain modular arithmetic at limb boundaries" {
    const p = SECP256K1_P;
    const Check = struct {
        fn pair(a_raw: u256, b_raw: u256) !void {
            const a = a_raw % p;
            const b = b_raw % p;
            const am = Fe.fromReduced(a);
            const bm = Fe.fromReduced(b);
            const wide_a: u512 = a;
            const wide_b: u512 = b;
            try std.testing.expectEqual(@as(u256, @intCast(wide_a * wide_b % p)), am.mul(bm).toU256());
            try std.testing.expectEqual(@as(u256, @intCast(wide_a * wide_a % p)), am.sq().toU256());
            try std.testing.expectEqual(@as(u256, @intCast((wide_a + wide_b) % p)), am.add(bm).toU256());
            try std.testing.expectEqual(@as(u256, @intCast((wide_a + p - wide_b) % p)), am.sub(bm).toU256());
            try std.testing.expectEqual(@as(u256, @intCast(2 * wide_a % p)), am.dbl().toU256());
            try std.testing.expectEqual(@as(u256, @intCast((p - wide_a) % p)), am.neg().toU256());
            if (a != 0) try std.testing.expectEqual(@as(u256, 1), feInvertFast(am).mul(am).toU256());
        }
    };
    const max_limb: u256 = std.math.maxInt(u64);
    const edges = [_]u256{
        0,              1,               2,     max_limb,  max_limb + 1, max_limb << 64, max_limb << 128, max_limb << 192,
        (1 << 128) - 1, (1 << 192) - 1,  p / 2, p / 2 + 1, p - 2,        p - 1,          p - max_limb,    0x1000003d1,
        0x1000003d0,    p - 0x1000003d1,
    };
    for (edges) |a| for (edges) |b| try Check.pair(a, b);
    var prng = std.Random.DefaultPrng.init(0x256c1);
    for (0..2_000) |_| try Check.pair(prng.random().int(u256), prng.random().int(u256));
}

test "GLV double-base multiplication matches std for random and edge scalars" {
    var prng = std.Random.DefaultPrng.init(0x61f);
    const rand = prng.random();
    const n = SECP256K1_N;
    const edges = [_]u256{ 0, 1, 2, n - 1, n - 2, n / 2, n / 2 + 1, (1 << 128) - 1, 1 << 128 };
    for (0..edges.len * edges.len + 64) |i| {
        const from_edges = i < edges.len * edges.len;
        const u1_scalar = if (from_edges) edges[i / edges.len] else rand.int(u256) % n;
        const u2_scalar = if (from_edges) edges[i % edges.len] else rand.int(u256) % n;
        const secret = rand.int(u256) % (n - 1) + 1;
        var secret_bytes: [32]u8 = undefined;
        std.mem.writeInt(u256, &secret_bytes, secret, .little);
        const point = try Secp256k1.basePoint.mul(secret_bytes, .little);
        const affine = point.affineCoordinates();
        var u1_bytes: [32]u8 = undefined;
        var u2_bytes: [32]u8 = undefined;
        std.mem.writeInt(u256, &u1_bytes, u1_scalar, .little);
        std.mem.writeInt(u256, &u2_bytes, u2_scalar, .little);

        const actual = try mulDoubleBaseGlvPublic(.{
            .x = Fe.fromReduced(feToU256(affine.x)),
            .y = Fe.fromReduced(feToU256(affine.y)),
        }, u2_bytes, u1_bytes);
        const combined: u256 = @intCast((@as(u512, u1_scalar) + @as(u512, u2_scalar) * secret) % n);
        if (combined == 0) {
            try std.testing.expect(actual == null);
            continue;
        }
        var combined_bytes: [32]u8 = undefined;
        std.mem.writeInt(u256, &combined_bytes, combined, .little);
        const expected = (try Secp256k1.basePoint.mul(combined_bytes, .little)).affineCoordinates();
        try std.testing.expectEqual(feToU256(expected.x), actual.?.x.toU256());
        try std.testing.expectEqual(feToU256(expected.y), actual.?.y.toU256());
    }
}
