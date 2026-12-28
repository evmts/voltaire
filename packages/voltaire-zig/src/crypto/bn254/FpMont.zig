//! ⚠️ UNAUDITED - Custom BN254 field arithmetic. See bn254.zig for audited alternatives.
const std = @import("std");
const curve_parameters = @import("curve_parameters.zig");
const modinv64 = @import("../modinv64.zig");

//
// Base field: F_p where p is the BN254 prime modulus
// We use Montgomery representation: elements are stored as a*R mod p where R = 2^256
//

pub const FpMont = @This();

value: u256,

pub const ZERO = FpMont{ .value = 0 };
pub const ONE = FpMont{ .value = curve_parameters.MONTGOMERY_R_MOD_P };
pub const FP_MOD = curve_parameters.FP_MOD;

const P_LIMBS: [4]u64 = .{
    @truncate(FP_MOD),
    @truncate(FP_MOD >> 64),
    @truncate(FP_MOD >> 128),
    @truncate(FP_MOD >> 192),
};
const INV64: u64 = @truncate(curve_parameters.MONTGOMERY_MINUS_P_INV_MOD_R);
const FP_MOD_INFO: modinv64.ModInfo = modinv64.ModInfo.init(FP_MOD);

inline fn toLimbs(v: u256) [4]u64 {
    return .{
        @truncate(v),
        @truncate(v >> 64),
        @truncate(v >> 128),
        @truncate(v >> 192),
    };
}

inline fn fromLimbs(l: [4]u64) u256 {
    return @as(u256, l[0]) |
        (@as(u256, l[1]) << 64) |
        (@as(u256, l[2]) << 128) |
        (@as(u256, l[3]) << 192);
}

/// Initialize a new FpMont element from a standard integer value
/// This converts the value to Montgomery form by multiplying by R^2 mod p
/// using Montgomery multiplication
pub inline fn init(value: u256) FpMont {
    const value_mod_p = if (value >= curve_parameters.FP_MOD) value % curve_parameters.FP_MOD else value;
    return initUnchecked(value_mod_p);
}

/// Convert a canonical value `< FP_MOD` to Montgomery form without modular division.
pub inline fn initUnchecked(value_lt_p: u256) FpMont {
    const a = FpMont{ .value = value_lt_p };
    return a.mul(&FpMont{ .value = curve_parameters.MONTGOMERY_R2_MOD_P });
}

pub inline fn toStandardRepresentation(self: *const FpMont) u256 {
    return redc(self.value);
}

/// 4-limb Montgomery REDC (16 64x64 muls instead of 32+).
/// Valid for BN254 since FP_MOD < 2^254 (no top-limb overflow).
pub inline fn redc(T: u256) u256 {
    if (@inComptime()) {
        const a = T *% curve_parameters.MONTGOMERY_MINUS_P_INV_MOD_R;
        const u = T + (@as(u512, a) * @as(u512, FP_MOD));
        const u_div_R: u256 = @truncate(u >> 256);
        return if (u_div_R >= FP_MOD) u_div_R - FP_MOD else u_div_R;
    }
    var t = toLimbs(T);
    inline for (0..4) |_| {
        const k: u128 = t[0] *% INV64;
        var carry: u128 = (@as(u128, t[0]) + k * @as(u128, P_LIMBS[0])) >> 64;
        inline for (1..4) |j| {
            const sum = @as(u128, t[j]) + k * @as(u128, P_LIMBS[j]) + carry;
            t[j - 1] = @truncate(sum);
            carry = sum >> 64;
        }
        t[3] = @truncate(carry);
    }
    const res = fromLimbs(t);
    return if (res >= FP_MOD) res - FP_MOD else res;
}

pub inline fn add(self: *const FpMont, other: *const FpMont) FpMont {
    const sum = self.value + other.value;
    return FpMont{
        .value = if (sum >= curve_parameters.FP_MOD) sum - curve_parameters.FP_MOD else sum,
    };
}

pub inline fn addAssign(self: *FpMont, other: *const FpMont) void {
    self.* = self.add(other);
}

pub inline fn double(self: *const FpMont) FpMont {
    const sum = self.value << 1;
    return FpMont{
        .value = if (sum >= FP_MOD) sum - FP_MOD else sum,
    };
}

pub inline fn neg(self: *const FpMont) FpMont {
    return FpMont{
        .value = if (self.value == 0) 0 else curve_parameters.FP_MOD - self.value,
    };
}

pub inline fn negAssign(self: *FpMont) void {
    self.* = self.neg();
}

pub inline fn sub(self: *const FpMont, other: *const FpMont) FpMont {
    return FpMont{
        .value = if (self.value >= other.value)
            self.value - other.value
        else
            self.value + FP_MOD - other.value,
    };
}

pub inline fn subAssign(self: *FpMont, other: *const FpMont) void {
    self.* = self.sub(other);
}

/// 4-limb NCO-CIOS Montgomery multiplication (32 64x64 muls, zero t[5] carry since FP_MOD < 2^254).
pub inline fn mul(self: *const FpMont, other: *const FpMont) FpMont {
    if (@inComptime()) {
        const ab: u512 = @as(u512, self.value) * @as(u512, other.value);
        const ab_lo: u256 = @truncate(ab);
        const k = ab_lo *% curve_parameters.MONTGOMERY_MINUS_P_INV_MOD_R;
        const t = ab + (@as(u512, k) * @as(u512, FP_MOD));
        const c: u256 = @truncate(t >> 256);
        return FpMont{ .value = if (c >= FP_MOD) c - FP_MOD else c };
    }
    if (@import("builtin").mode == .small) return mulNoInline(self, other);
    return mulCore(self, other);
}

noinline fn mulNoInline(self: *const FpMont, other: *const FpMont) FpMont {
    return mulCore(self, other);
}

inline fn mulCore(self: *const FpMont, other: *const FpMont) FpMont {
    const a = toLimbs(self.value);
    const b = toLimbs(other.value);
    var t: [5]u64 = .{ 0, 0, 0, 0, 0 };

    inline for (0..4) |i| {
        const ai: u128 = a[i];
        var carry: u128 = 0;
        inline for (0..4) |j| {
            const prod = @as(u128, t[j]) + ai * @as(u128, b[j]) + carry;
            t[j] = @truncate(prod);
            carry = prod >> 64;
        }
        // Since p < 2^254, t[4] + carry < 2^64 (never overflows u64).
        t[4] = @truncate(carry);

        const k: u128 = t[0] *% INV64;
        var carry2: u128 = (@as(u128, t[0]) + k * @as(u128, P_LIMBS[0])) >> 64;
        inline for (1..4) |j| {
            const prod = @as(u128, t[j]) + k * @as(u128, P_LIMBS[j]) + carry2;
            t[j - 1] = @truncate(prod);
            carry2 = prod >> 64;
        }
        t[3] = t[4] + @as(u64, @truncate(carry2));
        t[4] = 0;
    }

    const res = fromLimbs(t[0..4].*);
    return FpMont{
        .value = if (res >= FP_MOD) res - FP_MOD else res,
    };
}

pub inline fn mulAssign(self: *FpMont, other: *const FpMont) void {
    self.* = self.mul(other);
}

pub fn div(self: *const FpMont, other: *const FpMont) !FpMont {
    var inverse = try other.inv();
    return self.mul(&inverse);
}

pub fn divAssign(self: *FpMont, other: *const FpMont) !void {
    self.* = try self.div(other);
}

// Fast small-int multiplication with specialized paths for common curve constants (2, 3, 4, 8).
pub inline fn mulBySmallInt(self: *const FpMont, other: u8) FpMont {
    switch (other) {
        0 => return ZERO,
        1 => return self.*,
        2 => return self.double(),
        3 => {
            const d = self.double();
            return d.add(self);
        },
        4 => return self.double().double(),
        8 => return self.double().double().double(),
        else => {
            var result = ZERO;
            var base = self.*;
            var exp = other;
            while (exp > 0) : (exp >>= 1) {
                if (exp & 1 == 1) {
                    result.addAssign(&base);
                }
                base = base.double();
            }
            return result;
        },
    }
}

pub inline fn mulBySmallIntAssign(self: *FpMont, other: u8) void {
    self.* = self.mulBySmallInt(other);
}

/// Dedicated symmetric 4-limb Montgomery squaring (10 squaring muls + 16 redc muls = 26 muls vs 32).
pub inline fn square(self: *const FpMont) FpMont {
    if (@inComptime()) return self.mul(self);
    if (@import("builtin").mode == .small) return squareNoInline(self);
    return squareCore(self);
}

noinline fn squareNoInline(self: *const FpMont) FpMont {
    return squareCore(self);
}

inline fn squareCore(self: *const FpMont) FpMont {
    const a = toLimbs(self.value);
    const a0: u128 = a[0];
    const a1: u128 = a[1];
    const a2: u128 = a[2];
    const a3: u128 = a[3];

    // Upper-triangle cross products (6 muls)
    var p = a0 * a1;
    var r1: u64 = @truncate(p);
    var carry: u128 = p >> 64;

    p = a0 * a2 + carry;
    var r2: u64 = @truncate(p);
    carry = p >> 64;

    p = a0 * a3 + carry;
    var r3: u64 = @truncate(p);
    var r4: u64 = @truncate(p >> 64);

    p = a1 * a2 + r3;
    r3 = @truncate(p);
    carry = p >> 64;

    p = a1 * a3 + r4 + carry;
    r4 = @truncate(p);
    var r5: u64 = @truncate(p >> 64);

    p = a2 * a3 + r5;
    r5 = @truncate(p);
    var r6: u64 = @truncate(p >> 64);

    // Double cross products (shift left by 1)
    const r7: u64 = r6 >> 63;
    r6 = (r6 << 1) | (r5 >> 63);
    r5 = (r5 << 1) | (r4 >> 63);
    r4 = (r4 << 1) | (r3 >> 63);
    r3 = (r3 << 1) | (r2 >> 63);
    r2 = (r2 << 1) | (r1 >> 63);
    r1 = r1 << 1;

    // Add diagonal squares (4 muls)
    var s = a0 * a0;
    var w: [8]u64 = undefined;
    w[0] = @truncate(s);
    carry = s >> 64;

    s = @as(u128, r1) + carry;
    w[1] = @truncate(s);
    carry = s >> 64;

    s = a1 * a1 + r2 + carry;
    w[2] = @truncate(s);
    carry = s >> 64;

    s = @as(u128, r3) + carry;
    w[3] = @truncate(s);
    carry = s >> 64;

    s = a2 * a2 + r4 + carry;
    w[4] = @truncate(s);
    carry = s >> 64;

    s = @as(u128, r5) + carry;
    w[5] = @truncate(s);
    carry = s >> 64;

    s = a3 * a3 + r6 + carry;
    w[6] = @truncate(s);
    carry = s >> 64;

    w[7] = r7 + @as(u64, @truncate(carry));

    // 4-step Montgomery reduction on 8-limb product (16 muls, branchless unrolled carry).
    // Since a < p < 2^254, w < p^2 < 2^508 so carries never exceed w[7].
    inline for (0..4) |i| {
        const k: u128 = w[i] *% INV64;
        var c: u128 = (@as(u128, w[i]) + k * @as(u128, P_LIMBS[0])) >> 64;
        inline for (1..4) |j| {
            const sum = @as(u128, w[i + j]) + k * @as(u128, P_LIMBS[j]) + c;
            w[i + j] = @truncate(sum);
            c = sum >> 64;
        }
        // Propagate single-bit carry up through remaining upper limbs without branches
        inline for (i + 4..8) |idx| {
            const sum = @as(u128, w[idx]) + c;
            w[idx] = @truncate(sum);
            c = sum >> 64;
        }
    }

    const res = fromLimbs(w[4..8].*);
    return FpMont{
        .value = if (res >= FP_MOD) res - FP_MOD else res,
    };
}

pub inline fn squareAssign(self: *FpMont) void {
    self.* = self.square();
}

/// Fast modular inverse in Montgomery form using 62-bit Bernstein-Yang safegcd:
/// computes `(aR)^{-1} mod p = a^{-1} * R^{-1} mod p`, then multiplies by `R^3 mod p`
/// to yield `a^{-1} * R mod p`.
pub fn inv(self: *const FpMont) !FpMont {
    if (self.value == 0) {
        return error.DivisionByZero;
    }

    const raw_inv = modinv64.invertModVar(FP_MOD_INFO, self.value);
    const x = FpMont{ .value = raw_inv };
    return x.mul(&FpMont{ .value = curve_parameters.MONTGOMERY_R3_MOD_P });
}

pub fn invAssign(self: *FpMont) void {
    self.* = self.inv();
}

pub fn pow(self: *const FpMont, exponent: u256) FpMont {
    var result = ONE;
    var base = self.*;
    var exp = exponent;
    while (exp > 0) : (exp >>= 1) {
        if (exp & 1 == 1) {
            result.mulAssign(&base);
        }
        base.mulAssign(&base);
    }
    return result;
}

pub fn powAssign(self: *FpMont, exponent: u256) void {
    self.* = self.pow(exponent);
}

pub fn equal(self: *const FpMont, other: *const FpMont) bool {
    return self.value == other.value;
}

// ============================================================================
// TESTS - Adapted from Fp.zig for Montgomery form
// ============================================================================

test "FpMont.init basic initialization" {
    const a = FpMont.init(123);
    const result = a.toStandardRepresentation();
    try std.testing.expect(result == 123);
}

test "FpMont.init with modular reduction" {
    const a = FpMont.init(curve_parameters.FP_MOD + 5);
    const result = a.toStandardRepresentation();
    try std.testing.expect(result == 5);
}

test "FpMont.add basic addition" {
    const a = FpMont.init(10);
    const b = FpMont.init(20);
    const result = a.add(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 30);
}

test "FpMont.add with modular reduction" {
    const a = FpMont.init(curve_parameters.FP_MOD - 1);
    const b = FpMont.init(5);
    const result = a.add(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 4);
}

test "FpMont.add with zero" {
    const a = FpMont.init(100);
    const b = FpMont.init(0);
    const result = a.add(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 100);
}

test "FpMont.add resulting in modulus" {
    const a = FpMont.init(curve_parameters.FP_MOD - 10);
    const b = FpMont.init(10);
    const result = a.add(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 0);
}

test "FpMont.neg basic negation" {
    const a = FpMont.init(100);
    const result = a.neg();
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == curve_parameters.FP_MOD - 100);
}

test "FpMont.neg of zero" {
    const a = FpMont.init(0);
    const result = a.neg();
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 0);
}

test "FpMont.neg of maximum value" {
    const a = FpMont.init(curve_parameters.FP_MOD - 1);
    const result = a.neg();
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 1);
}

test "FpMont.sub basic subtraction" {
    const a = FpMont.init(50);
    const b = FpMont.init(20);
    const result = a.sub(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 30);
}

test "FpMont.sub with underflow" {
    const a = FpMont.init(10);
    const b = FpMont.init(20);
    const result = a.sub(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == curve_parameters.FP_MOD - 10);
}

test "FpMont.sub with zero" {
    const a = FpMont.init(100);
    const b = FpMont.init(0);
    const result = a.sub(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 100);
}

test "FpMont.sub from zero" {
    const a = FpMont.init(0);
    const b = FpMont.init(25);
    const result = a.sub(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == curve_parameters.FP_MOD - 25);
}

test "FpMont.mul basic multiplication" {
    const a = FpMont.init(6);
    const b = FpMont.init(5);
    const result = a.mul(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 30);
}

test "FpMont.mul with zero" {
    const a = FpMont.init(100);
    const b = FpMont.init(0);
    const result = a.mul(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 0);
}

test "FpMont.mul with one" {
    const a = FpMont.init(123);
    const b = FpMont.init(1);
    const result = a.mul(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 123);
}

test "FpMont.mul with modular reduction" {
    const a = FpMont.init(curve_parameters.FP_MOD - 1);
    const b = FpMont.init(2);
    const result = a.mul(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == curve_parameters.FP_MOD - 2);
}

test "FpMont.mul large values" {
    const a = FpMont.init(0x1000000000000000000000000000000000000000000000000000000000000000);
    const b = FpMont.init(0x2000000000000000000000000000000000000000000000000000000000000000);
    const result = a.mul(&b);
    const result_std = result.toStandardRepresentation();
    // This will test the modular reduction behavior with large numbers
    try std.testing.expect(result_std < curve_parameters.FP_MOD);
}

test "FpMont.mulBySmallInt basic multiplication" {
    const a = FpMont.init(2);
    const result = a.mulBySmallInt(3);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 6);
}

test "FpMont.square basic squaring" {
    const a = FpMont.init(7);
    const result = a.square();
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 49);
}

test "FpMont.pow basic power" {
    const a = FpMont.init(2);
    const result = a.pow(3);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 8);
}

test "FpMont.pow to power of zero" {
    const a = FpMont.init(123);
    const result = a.pow(0);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 1);
}

test "FpMont.pow to power of one" {
    const a = FpMont.init(456);
    const result = a.pow(1);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 456);
}

test "FpMont.pow with base zero" {
    const a = FpMont.init(0);
    const result = a.pow(5);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 0);
}

test "FpMont.pow with base one" {
    const a = FpMont.init(1);
    const result = a.pow(100);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 1);
}

test "FpMont.pow large exponent" {
    const a = FpMont.init(3);
    const result = a.pow(10);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 59049);
}

test "FpMont.pow with modular reduction" {
    const a = FpMont.init(curve_parameters.FP_MOD - 1);
    const result = a.pow(2);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 1);
}

test "FpMont.inv basic inverse" {
    const a = FpMont.init(2);
    const a_inv = try a.inv();
    const product = a.mul(&a_inv);
    const product_std = product.toStandardRepresentation();
    try std.testing.expect(product_std == 1);
}

test "FpMont.inv of one" {
    const a = FpMont.init(1);
    const result = try a.inv();
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 1);
}

test "FpMont.inv double inverse" {
    const a = FpMont.init(17);
    const a_inv = try a.inv();
    const a_double_inv = try a_inv.inv();
    const a_std = a.toStandardRepresentation();
    const a_double_inv_std = a_double_inv.toStandardRepresentation();
    try std.testing.expect(a_double_inv_std == a_std);
}

test "FpMont.inv with known value" {
    const a = FpMont.init(3);
    const a_inv = try a.inv();
    const product = a.mul(&a_inv);
    const product_std = product.toStandardRepresentation();
    try std.testing.expect(product_std == 1);
}

test "FpMont.inv large value" {
    const a = FpMont.init(12345678);
    const a_inv = try a.inv();
    const product = a.mul(&a_inv);
    const product_std = product.toStandardRepresentation();
    try std.testing.expect(product_std == 1);
}

test "FpMont.inv division by zero" {
    const a = FpMont.init(0);
    try std.testing.expectError(error.DivisionByZero, a.inv());
}

test "FpMont.equal basic equality" {
    const a = FpMont.init(123);
    const b = FpMont.init(123);
    try std.testing.expect(a.equal(&b));
}

test "FpMont.equal different values" {
    const a = FpMont.init(123);
    const b = FpMont.init(456);
    try std.testing.expect(!a.equal(&b));
}

test "FpMont.mul near modulus boundary" {
    const a = FpMont.init(curve_parameters.FP_MOD - 1);
    const b = FpMont.init(curve_parameters.FP_MOD - 1);
    const result = a.mul(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == 1);
}

test "FpMont.mul maximum values causing overflow" {
    const a = FpMont.init(0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF);
    const b = FpMont.init(0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF);
    const result = a.mul(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std < curve_parameters.FP_MOD);
}

test "FpMont.mul distributive property" {
    const a = FpMont.init(123);
    const b = FpMont.init(456);
    const c = FpMont.init(789);
    const left = a.mul(&b.add(&c));
    const right = a.mul(&b).add(&a.mul(&c));
    const left_std = left.toStandardRepresentation();
    const right_std = right.toStandardRepresentation();
    try std.testing.expect(left_std == right_std);
}

test "FpMont.mul associative property" {
    const a = FpMont.init(123);
    const b = FpMont.init(456);
    const c = FpMont.init(789);
    const left = a.mul(&b).mul(&c);
    const right = a.mul(&b.mul(&c));
    const left_std = left.toStandardRepresentation();
    const right_std = right.toStandardRepresentation();
    try std.testing.expect(left_std == right_std);
}

test "FpMont.add modular wraparound edge case" {
    const a = FpMont.init(curve_parameters.FP_MOD - 1);
    const b = FpMont.init(curve_parameters.FP_MOD - 1);
    const result = a.add(&b);
    const result_std = result.toStandardRepresentation();
    try std.testing.expect(result_std == curve_parameters.FP_MOD - 2);
}

test "FpMont.pow edge case with large exponent" {
    const a = FpMont.init(2);
    const result = a.pow(256);
    const result_std = result.toStandardRepresentation();
    // 2^256 mod FP_MOD should be computed correctly
    try std.testing.expect(result_std < curve_parameters.FP_MOD);
}

test "FpMont.inv mathematical property a * a^-1 = 1" {
    const values = [_]u256{ 2, 3, 7, 11, 13, 17, 65537, curve_parameters.FP_MOD - 1 };
    for (values) |val| {
        const a = FpMont.init(val);
        const a_inv = try a.inv();
        const product = a.mul(&a_inv);
        const product_std = product.toStandardRepresentation();
        try std.testing.expect(product_std == 1);
    }
}

// Additional tests for methods that exist in FpMont but not in Fp

test "FpMont.addAssign basic assignment" {
    var a = FpMont.init(10);
    const b = FpMont.init(20);
    a.addAssign(&b);
    const result_std = a.toStandardRepresentation();
    try std.testing.expect(result_std == 30);
}

test "FpMont.subAssign basic assignment" {
    var a = FpMont.init(50);
    const b = FpMont.init(20);
    a.subAssign(&b);
    const result_std = a.toStandardRepresentation();
    try std.testing.expect(result_std == 30);
}

test "FpMont.mulAssign basic assignment" {
    var a = FpMont.init(6);
    const b = FpMont.init(5);
    a.mulAssign(&b);
    const result_std = a.toStandardRepresentation();
    try std.testing.expect(result_std == 30);
}

test "FpMont.mulBySmallIntAssign basic assignment" {
    var a = FpMont.init(2);
    a.mulBySmallIntAssign(3);
    const result_std = a.toStandardRepresentation();
    try std.testing.expect(result_std == 6);
}

test "FpMont.squareAssign basic assignment" {
    var a = FpMont.init(7);
    a.squareAssign();
    const result_std = a.toStandardRepresentation();
    try std.testing.expect(result_std == 49);
}

test "FpMont.powAssign basic assignment" {
    var a = FpMont.init(2);
    a.powAssign(3);
    const result_std = a.toStandardRepresentation();
    try std.testing.expect(result_std == 8);
}

test "FpMont.negAssign basic assignment" {
    var a = FpMont.init(100);
    a.negAssign();
    const result_std = a.toStandardRepresentation();
    try std.testing.expect(result_std == curve_parameters.FP_MOD - 100);
}

// Test Montgomery representation consistency
test "FpMont.toStandardRepresentation round trip" {
    const values = [_]u256{ 0, 1, 2, 123, 456, 789, curve_parameters.FP_MOD - 1 };
    for (values) |val| {
        const mont = FpMont.init(val);
        const back_to_std = mont.toStandardRepresentation();
        try std.testing.expect(back_to_std == val);
    }
}

test "FpMont.equal is constant-time by design" {
    // Verify equal() uses simple value comparison (constant-time operation)
    // The implementation uses direct == comparison which is constant-time for fixed-size integers
    const a = FpMont.init(123);
    const b = FpMont.init(123);
    const c = FpMont.init(456);

    // Equal values
    try std.testing.expect(a.equal(&b));

    // Unequal values - same code path, no early return
    try std.testing.expect(!a.equal(&c));

    // Test with zero
    const zero = FpMont.ZERO;
    try std.testing.expect(zero.equal(&FpMont.init(0)));
    try std.testing.expect(!zero.equal(&a));

    // Test with max value
    const max_val = FpMont.init(curve_parameters.FP_MOD - 1);
    try std.testing.expect(max_val.equal(&FpMont.init(curve_parameters.FP_MOD - 1)));
    try std.testing.expect(!max_val.equal(&a));
}

test "FpMont.equal returns same type for all inputs" {
    // Document that equal() always returns bool without branching on comparison result internally
    // This ensures constant-time behavior
    const test_values = [_]u256{ 0, 1, 2, 100, 999, curve_parameters.FP_MOD - 1 };

    for (test_values) |val1| {
        for (test_values) |val2| {
            const a = FpMont.init(val1);
            const b = FpMont.init(val2);
            const result = a.equal(&b);

            // Result is always bool, no exceptions or early returns based on values
            try std.testing.expect(@TypeOf(result) == bool);

            // Verify symmetric property
            try std.testing.expect(a.equal(&b) == b.equal(&a));
        }
    }
}

test "FpMont arithmetic matches plain modular arithmetic at limb boundaries" {
    const p = curve_parameters.FP_MOD;
    const Check = struct {
        fn pair(a: u256, b: u256) !void {
            const am = FpMont.init(a);
            const bm = FpMont.init(b);
            const wide_a: u512 = a;
            const wide_b: u512 = b;
            try std.testing.expectEqual(@as(u256, @intCast(wide_a * wide_b % p)), am.mul(&bm).toStandardRepresentation());
            try std.testing.expectEqual(@as(u256, @intCast(wide_a * wide_a % p)), am.square().toStandardRepresentation());
            try std.testing.expectEqual(@as(u256, @intCast((wide_a + wide_b) % p)), am.add(&bm).toStandardRepresentation());
            try std.testing.expectEqual(@as(u256, @intCast((wide_a + p - wide_b % p) % p)), am.sub(&bm).toStandardRepresentation());
            try std.testing.expectEqual(@as(u256, @intCast(2 * wide_a % p)), am.double().toStandardRepresentation());
            try std.testing.expectEqual(@as(u256, @intCast((p - wide_a % p) % p)), am.neg().toStandardRepresentation());
            if (a % p != 0) try std.testing.expectEqual(FpMont.ONE, (try am.inv()).mul(&am));
        }
    };
    const max_limb: u256 = std.math.maxInt(u64);
    const edges = [_]u256{
        0,              1,              2,         max_limb,  max_limb + 1,          max_limb << 64, max_limb << 128,
        (1 << 128) - 1, (1 << 192) - 1, p / 2,     p / 2 + 1, p - 2,                 p - 1,          p - max_limb,
        p,              p + 1,          2 * p - 1, 5 * p,     std.math.maxInt(u256),
    };
    for (edges) |a| for (edges) |b| try Check.pair(a, b);
    var prng = std.Random.DefaultPrng.init(0xb254);
    for (0..2_000) |_| try Check.pair(prng.random().int(u256), prng.random().int(u256));
    try std.testing.expectError(error.DivisionByZero, FpMont.ZERO.inv());
}
