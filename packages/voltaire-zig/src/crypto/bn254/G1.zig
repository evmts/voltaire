//! ⚠️ UNAUDITED - Custom BN254 G1 implementation. See bn254.zig for audited alternatives.
const std = @import("std");
const FpMont = @import("FpMont.zig");
const Fr = @import("Fr.zig");
const curve_parameters = @import("curve_parameters.zig");
const wnaf = @import("NAF.zig").wnaf;

//G1 is the group of points on the elliptic curve y^2 = x^3 + 3
// We use the Jacobian projective coordinates to represent the points
pub const G1 = @This();
x: FpMont,
y: FpMont,
z: FpMont,

pub const INFINITY = curve_parameters.G1_INFINITY;
pub const GENERATOR = curve_parameters.G1_GENERATOR;

pub fn isInfinity(self: *const G1) bool {
    return self.z.value == 0;
}

// Unchecked constructor
pub fn initUnchecked(x: *const FpMont, y: *const FpMont, z: *const FpMont) G1 {
    return G1{ .x = x.*, .y = y.*, .z = z.* };
}

// Checked constructor - validates point is on curve
pub fn init(x: *const FpMont, y: *const FpMont, z: *const FpMont) !G1 {
    const point = G1{ .x = x.*, .y = y.*, .z = z.* };
    if (!point.isOnCurve()) {
        return error.InvalidPoint;
    }
    return point;
}

pub fn toAffine(self: *const G1) G1 {
    if (self.isInfinity()) {
        return INFINITY;
    }
    // z cannot be zero here since we checked isInfinity above
    // If inv() fails, it means z is zero which violates the invariant
    const z_inv = self.z.inv() catch |err| {
        std.debug.panic("G2.toAffine: z inversion failed (z should not be zero): {}", .{err});
    };
    const z_inv_sq = z_inv.mul(&z_inv);
    const z_inv_cubed = z_inv_sq.mul(&z_inv);

    return G1{
        .x = self.x.mul(&z_inv_sq),
        .y = self.y.mul(&z_inv_cubed),
        .z = FpMont.ONE,
    };
}

pub fn isOnCurve(self: *const G1) bool {
    if (self.isInfinity()) return true;

    // BN254 Jacobian equation: Y² = X³ + 3Z⁶
    const y_squared = self.y.mul(&self.y);
    const x_cubed = self.x.mul(&self.x).mul(&self.x);
    const z_squared = self.z.mul(&self.z);
    const z_sixth = z_squared.mul(&z_squared).mul(&z_squared);
    const rhs = x_cubed.add(&z_sixth.mulBySmallInt(3));

    return y_squared.equal(&rhs);
}

pub fn neg(self: *const G1) G1 {
    return G1{
        .x = self.x,
        .y = self.y.neg(),
        .z = self.z,
    };
}

pub fn negAssign(self: *G1) void {
    self.* = self.neg();
}

pub fn equal(self: *const G1, other: *const G1) bool {
    const selfInf = self.isInfinity();
    const otherInf = other.isInfinity();

    if (selfInf and otherInf) {
        return true;
    }
    if (selfInf != otherInf) {
        return false;
    }

    // Both not infinity: cross-multiply to compare
    // For X coordinates: X1/Z1² = X2/Z2² => X1 * Z2² = X2 * Z1²
    const Z1_sq = self.z.mul(&self.z);
    const Z2_sq = other.z.mul(&other.z);
    const X1_Z2_sq = self.x.mul(&Z2_sq);
    const X2_Z1_sq = other.x.mul(&Z1_sq);

    // For Y coordinates: Y1/Z1³ = Y2/Z2³ => Y1 * Z2³ = Y2 * Z1³
    const Z1_cubed = Z1_sq.mul(&self.z);
    const Z2_cubed = Z2_sq.mul(&other.z);
    const Y1_Z2_cubed = self.y.mul(&Z2_cubed);
    const Y2_Z1_cubed = other.y.mul(&Z1_cubed);

    return X1_Z2_sq.equal(&X2_Z1_sq) and Y1_Z2_cubed.equal(&Y2_Z1_cubed);
}

pub fn sub(self: *const G1, other: *const G1) G1 {
    return self.add(&other.neg());
}

pub fn subAssign(self: *G1, other: *const G1) void {
    self.* = self.sub(other);
}

pub fn double(self: *const G1) G1 {
    // Compute intermediate values
    const X_squared = self.x.mul(&self.x); // X²
    const Y_squared = self.y.mul(&self.y); // Y²
    const Y_fourth = Y_squared.mul(&Y_squared); // Y⁴

    // S = 4XY²
    const S = self.x.mul(&Y_squared).mulBySmallInt(4);

    // M = 3X²
    const M = X_squared.mulBySmallInt(3);

    // X' = M² - 2S
    const M_squared = M.mul(&M);
    const two_S = S.mulBySmallInt(2);
    const x_result = M_squared.sub(&two_S);

    // Y' = M(S - X') - 8Y⁴
    const S_minus_X = S.sub(&x_result);

    //const eight_Y_fourth = Y_fourth.mul(&Fp.init(8));
    const eight_Y_fourth = Y_fourth.mulBySmallInt(8);

    const y_result = M.mul(&S_minus_X).sub(&eight_Y_fourth);

    // Z' = 2YZ
    const z_result = self.y.mul(&self.z).mulBySmallInt(2);

    return G1{ .x = x_result, .y = y_result, .z = z_result };
}

pub fn doubleAssign(self: *G1) void {
    self.* = self.double();
}

pub fn add(self: *const G1, other: *const G1) G1 {
    if (self.isInfinity()) {
        return other.*;
    }
    if (other.isInfinity()) {
        return self.*;
    }

    // Compute U1 = X1 * Z2² and U2 = X2 * Z1²
    const Z1_sq = self.z.mul(&self.z);
    const Z2_sq = other.z.mul(&other.z);
    const U1 = self.x.mul(&Z2_sq);
    const U2 = other.x.mul(&Z1_sq);

    // Compute S1 = Y1 * Z2³ and S2 = Y2 * Z1³
    const Z1_cubed = Z1_sq.mul(&self.z);
    const Z2_cubed = Z2_sq.mul(&other.z);
    const S1 = self.y.mul(&Z2_cubed);
    const S2 = other.y.mul(&Z1_cubed);

    // Check if points are equal or negatives
    if (U1.equal(&U2)) {
        if (S1.equal(&S2)) {
            return self.double();
        }
        return INFINITY;
    }

    // Compute H = U2 - U1 and R = S2 - S1
    const H = U2.sub(&U1);
    const R = S2.sub(&S1);

    // Compute H², H³, and intermediate values
    const H_sq = H.mul(&H);
    const H_cubed = H_sq.mul(&H);
    const U1_H_sq = U1.mul(&H_sq);

    // X3 = R² - H³ - 2*U1*H²
    const R_sq = R.mul(&R);
    const two_U1_H_sq = U1_H_sq.mulBySmallInt(2);
    const result_x = R_sq.sub(&H_cubed).sub(&two_U1_H_sq);

    // Y3 = R*(U1*H² - X3) - S1*H³
    const result_y = R.mul(&U1_H_sq.sub(&result_x)).sub(&S1.mul(&H_cubed));

    // Z3 = Z1 * Z2 * H
    const result_z = self.z.mul(&other.z).mul(&H);

    return G1{ .x = result_x, .y = result_y, .z = result_z };
}

pub fn addAssign(self: *G1, other: *const G1) void {
    self.* = self.add(other);
}

// This is a easy to compute morphism, G -> λG, where λ is a fixed field element, it can be found in curve_parameters.zig
pub fn glsEndomorphism(self: *const G1) G1 {
    const cube_root = FpMont.init(curve_parameters.G1_SCALAR.cube_root);
    return G1{
        .x = self.x.mul(&cube_root),
        .y = self.y,
        .z = self.z,
    };
}

// This is a decomposition of a scalar into two signed 128-bit integers such that:
//   scalar ≡ (k1_neg ? -k1 : k1) - λ * (k2_neg ? -k2 : k2) (mod FR_MOD)
// Both |k1| and |k2| are strictly < 2^127 for every reduced scalar in [0, FR_MOD).
pub const scalar_decomposition = struct {
    k1: u128,
    k2: u128,
    k1_neg: bool = false,
    k2_neg: bool = false,
};

// Multipliers `round(2^256 * v / FR_MOD)` for the two lattice quotients. They
// replace a 512-bit division on every scalar multiplication.
const glv_multiplier_1 = glvMultiplier(curve_parameters.G1_SCALAR.lattice_basis[1].y);
const glv_multiplier_2 = glvMultiplier(curve_parameters.G1_SCALAR.lattice_basis[0].y);

fn glvMultiplier(comptime component: comptime_int) comptime_int {
    return ((component << 257) + curve_parameters.FR_MOD) / (2 * curve_parameters.FR_MOD);
}

pub fn decomposeScalar(scalar: u256) scalar_decomposition {
    const k = scalar % curve_parameters.FR_MOD;
    const v1, const v2 = curve_parameters.G1_SCALAR.lattice_basis;

    // Each quotient is within 0.6 of its exact value, so both halves stay below
    // 0.6 * (|v1| + |v2|) < 2^127. Wrapping u256 arithmetic is therefore exact.
    const half: u384 = 1 << 255;
    const c1: u256 = @intCast((@as(u384, k) * glv_multiplier_1 + half) >> 256);
    const c2: u256 = @intCast((@as(u384, k) * glv_multiplier_2 + half) >> 256);
    const k1: i256 = @bitCast(k -% c1 *% v1.x -% c2 *% v2.x);
    const k2: i256 = @bitCast(c2 *% v2.y -% c1 *% v1.y);

    return scalar_decomposition{
        .k1 = @intCast(@abs(k1)),
        .k2 = @intCast(@abs(k2)),
        .k1_neg = k1 < 0,
        .k2_neg = k2 < 0,
    };
}

//creates a table of size size containing P, 3P, 5P, 7P, ..., (2*size-1)P
pub fn createTable(self: *const G1, size: comptime_int) [size]G1 {
    var result: [size]G1 = undefined;
    result[0] = self.*;
    const double_point = self.double();
    for (0..size - 1) |i| {
        result[i + 1] = result[i].add(&double_point);
    }
    return result;
}

// This uses GLS in NAF: k ≡ s1*k1 - λ*(s2*k2) (mod FR_MOD) with s1, s2 in {-1, +1}.
// We then use Shamir's trick to reduce the number of doublings.
pub fn mulByInt(self: *const G1, scalar: u256, window_size: comptime_int) G1 {
    const reduced = scalar % curve_parameters.FR_MOD;
    if (self.isInfinity() or reduced == 0) return INFINITY;

    const decomposition = decomposeScalar(reduced);
    const wnaf_k1 = wnaf(window_size, u128, decomposition.k1);
    const wnaf_k2 = wnaf(window_size, u128, decomposition.k2);

    const table_size = 1 << (window_size - 2);
    const p_base = if (decomposition.k1_neg) self.neg() else self.*;
    const endo = self.glsEndomorphism();
    const q_base = if (decomposition.k2_neg) endo else endo.neg();
    const PTable = p_base.createTable(table_size);
    const QTable = q_base.createTable(table_size);

    var result = INFINITY;

    // wnaf(w, u128, k) has 129 digits (indices 0..128) for carry-out.
    var i: usize = wnaf_k1.len;
    while (i > 0) {
        i -= 1;
        result.doubleAssign();

        const k1_bit = wnaf_k1[i];
        const k2_bit = wnaf_k2[i];
        if (k1_bit != 0) {
            const index = @abs(k1_bit) >> 1;
            if (k1_bit < 0) {
                result.addAssign(&PTable[index].neg());
            } else {
                result.addAssign(&PTable[index]);
            }
        }
        if (k2_bit != 0) {
            const index = @abs(k2_bit) >> 1;
            if (k2_bit < 0) {
                result.addAssign(&QTable[index].neg());
            } else {
                result.addAssign(&QTable[index]);
            }
        }
    }
    return result;
}

pub fn mul(self: *const G1, scalar: *const Fr) G1 {
    return self.mulByInt(scalar.value, curve_parameters.G1_SCALAR.window_size);
}

pub fn mulAssign(self: *G1, scalar: *const Fr) void {
    self.* = self.mul(scalar);
}

// ============================================================================
// TESTS - Adapted from g1.zig for Montgomery form
// ============================================================================

test "G1.add opposite" {
    const Gen = G1.GENERATOR;
    const minusG = Gen.neg();
    const G_plus_minusG = Gen.add(&minusG);
    try std.testing.expect(G_plus_minusG.isInfinity());
}

test "G1.add" {
    const Gen = G1.GENERATOR;
    const Gen2 = G1{
        .x = FpMont.init(21888242871839275222246405745257275088696311157297823662689037894645226208560),
        .y = FpMont.init(21888242871839275222246405745257275088696311157297823662689037894645226208572),
        .z = FpMont.init(4),
    };
    const expected_result = G1{
        .x = FpMont.init(119872),
        .y = FpMont.init(21888242871839275222246405745257275088696311157297823662689037894645159203143),
        .z = FpMont.init(312),
    };
    try std.testing.expect(Gen.add(&Gen2).equal(&expected_result));
}

test "G1.double" {
    const Gen = G1.GENERATOR;
    const doubleG = Gen.double();
    const expected_result = G1{
        .x = FpMont.init(21888242871839275222246405745257275088696311157297823662689037894645226208560),
        .y = FpMont.init(21888242871839275222246405745257275088696311157297823662689037894645226208572),
        .z = FpMont.init(4),
    };

    try std.testing.expect(doubleG.equal(&expected_result));
}

test "G1.mul" {
    const Gen = G1.GENERATOR;
    const minus_G = Gen.mul(&Fr.init(1).neg());
    const G_plus_minus_G = Gen.add(&minus_G);
    try std.testing.expect(G_plus_minus_G.isInfinity());
}

test "G1.isOnCurve generator" {
    const gen = G1.GENERATOR;
    try std.testing.expect(gen.isOnCurve());
}

test "G1.isOnCurve identity" {
    const identity = G1.INFINITY;
    try std.testing.expect(identity.isOnCurve());
}

test "G1.isOnCurve random point" {
    const k = 7; // example scalar
    const random_point = G1.GENERATOR.mul(&Fr.init(k));
    try std.testing.expect(random_point.isOnCurve());
}

test "G1.equal generator to itself" {
    const gen = G1.GENERATOR;
    try std.testing.expect(gen.equal(&gen));
}

test "G1.equal different representations same point" {
    const gen = G1.GENERATOR;
    const scaled_gen = G1{
        .x = gen.x.mul(&FpMont.init(4)), // scale by 2²
        .y = gen.y.mul(&FpMont.init(8)), // scale by 2³
        .z = gen.z.mul(&FpMont.init(2)), // scale by 2
    };
    try std.testing.expect(gen.equal(&scaled_gen));
}

test "G1.toAffine random point" {
    const k = 13; // example scalar
    const random_point = G1.GENERATOR.mul(&Fr.init(k));
    const affine = random_point.toAffine();

    const expected_result = G1{
        .x = FpMont.init(2672242651313367459976336264061690128665099451055893690004467838496751824703),
        .y = FpMont.init(18247534626997477790812670345925575171672701304065784723769023620148097699216),
        .z = FpMont.ONE, // affine points have z = 1
    };

    try std.testing.expect(affine.equal(&expected_result));
    try std.testing.expect(affine.isOnCurve());
}

test "G1.add generator to identity" {
    const gen = G1.GENERATOR;
    const identity = G1.INFINITY;
    const result = gen.add(&identity);
    try std.testing.expect(result.equal(&gen));
}

test "G1.add random points" {
    const k1 = 3; // example scalar
    const k2 = 5; // example scalar
    const point1 = G1.GENERATOR.mul(&Fr.init(k1));
    const point2 = G1.GENERATOR.mul(&Fr.init(k2));
    const result = point1.add(&point2);

    const expected_result = G1{
        .x = FpMont.init(41677742803929195922238593),
        .y = FpMont.init(269065159484683478575364835230449703617),
        .z = FpMont.init(712815062608),
    };

    try std.testing.expect(result.equal(&expected_result));
    try std.testing.expect(result.isOnCurve());
}

test "G1.add commutativity" {
    const k1 = 11; // example scalar
    const k2 = 17; // example scalar
    const point1 = G1.GENERATOR.mul(&Fr.init(k1));
    const point2 = G1.GENERATOR.mul(&Fr.init(k2));

    const result1 = point1.add(&point2);
    const result2 = point2.add(&point1);
    try std.testing.expect(result1.equal(&result2));
}

test "G1.double identity" {
    const identity = G1.INFINITY;
    const result = identity.double();
    try std.testing.expect(result.isInfinity());
}

test "G1.double random point" {
    const k = 9; // example scalar
    const random_point = G1.GENERATOR.mul(&Fr.init(k));
    const doubled = random_point.double();

    const expected_result = G1{
        .x = FpMont.init(16214338358589738794944521397038398142658042174982207107873684518498175669939),
        .y = FpMont.init(11686337248854933627526225912767414320106940505209835321155346996117578735613),
        .z = FpMont.init(2952297635626254264598100546197407825999396807330657291329469442697244479715),
    };

    try std.testing.expect(doubled.equal(&expected_result));
    try std.testing.expect(doubled.isOnCurve());
}

test "G1.chain operations" {
    const gen = G1.GENERATOR;
    const doubled = gen.double();
    const quadrupled = doubled.double();
    const gen_times_four = gen.add(&gen).add(&gen).add(&gen);
    try std.testing.expect(quadrupled.equal(&gen_times_four));
}

// Additional tests for assignment methods
test "G1.addAssign basic assignment" {
    var a = G1.GENERATOR;
    const b = G1.GENERATOR.double();
    const expected = a.add(&b);
    a.addAssign(&b);
    try std.testing.expect(a.equal(&expected));
}

test "G1.doubleAssign basic assignment" {
    var a = G1.GENERATOR;
    const expected = a.double();
    a.doubleAssign();
    try std.testing.expect(a.equal(&expected));
}

test "G1.negAssign basic assignment" {
    var a = G1.GENERATOR;
    const expected = a.neg();
    a.negAssign();
    try std.testing.expect(a.equal(&expected));
}

test "G1.mulAssign basic assignment" {
    var a = G1.GENERATOR;
    const scalar = Fr.init(7);
    const expected = a.mul(&scalar);
    a.mulAssign(&scalar);
    try std.testing.expect(a.equal(&expected));
}

test "G1.glsEndomorphism" {
    const gen = G1.GENERATOR;

    const test_values = [_]Fr{
        Fr.init(1),
        Fr.init(2654765),
        Fr.init(34567898765434567898765434567898765434567898765434567898765434567898765434567),
        Fr.init(45677654345678987654345678987654345678987654345678987654345678),
        Fr.init(5678456789876543456789876543456789876543456789876543456789876543456789),
    };

    for (test_values) |value| {
        const point = gen.mul(&value);
        const endo = point.glsEndomorphism();
        const point_times_lambda = point.mul(&Fr.init(curve_parameters.G1_SCALAR.lambda));
        try std.testing.expect(point_times_lambda.equal(&endo));
    }
}

test "G1.decomposeScalar" {
    const lambda = curve_parameters.G1_SCALAR.lambda;

    const test_values = [_]Fr{
        Fr.init(1),
        Fr.init(2654765),
        Fr.init(34567898765434567898765434567898765434567898765434567898765434567898765434567),
        Fr.init(45677654345678987654345678987654345678987654345678987654345678),
        Fr.init(5678456789876543456789876543456789876543456789876543456789876543456789),
    };

    for (test_values) |value| {
        const decomposition = G1.decomposeScalar(value.value);
        const signed_k1: i512 = if (decomposition.k1_neg) -@as(i512, decomposition.k1) else @as(i512, decomposition.k1);
        const signed_k2: i512 = if (decomposition.k2_neg) -@as(i512, decomposition.k2) else @as(i512, decomposition.k2);
        try std.testing.expectEqual(@as(i512, @intCast(value.value)), @mod(signed_k1 - @as(i512, lambda) * signed_k2, curve_parameters.FR_MOD));
    }
}

fn naiveDoubleAndAdd(point: *const G1, scalar: u256) G1 {
    var result = G1.INFINITY;
    var base = point.*;
    var k = scalar % curve_parameters.FR_MOD;
    while (k != 0) : (k >>= 1) {
        if ((k & 1) == 1) result.addAssign(&base);
        base.doubleAssign();
    }
    return result;
}

test "G1.decomposeScalar recomposes and stays within the rounding bound at quotient boundaries" {
    const r = curve_parameters.FR_MOD;
    const lambda: i512 = curve_parameters.G1_SCALAR.lambda;
    const basis = curve_parameters.G1_SCALAR.lattice_basis;
    var prng = std.Random.DefaultPrng.init(0x254_0127);
    const rand = prng.random();

    for (0..512) |i| {
        // Quotients change at k = (2c + 1) * r / 2v and are exact at k = c * r / v.
        const v: u512 = @intCast(if (i % 2 == 0) basis[1].y else basis[0].y);
        const c = rand.int(u512) % v;
        const numerator = if (i % 4 < 2) c * r / v else (2 * c + 1) * r / (2 * v);
        const center: u256 = @intCast(numerator % r);
        for (0..4) |offset| {
            const k = (center + offset + r - 1) % r;
            const d = G1.decomposeScalar(k);
            // Rounding down instead would leave halves almost twice this size.
            try std.testing.expect(10 * @as(u256, d.k1) < 6 * (@as(u256, basis[0].x) + basis[1].x));
            try std.testing.expect(10 * @as(u256, d.k2) < 6 * (@as(u256, basis[0].y) + basis[1].y));
            const k1: i512 = if (d.k1_neg) -@as(i512, d.k1) else d.k1;
            const k2: i512 = if (d.k2_neg) -@as(i512, d.k2) else d.k2;
            try std.testing.expectEqual(@as(i512, k), @mod(k1 - lambda * k2, r));
        }
    }
}

test "G1.mulByInt handles negative-k2 GLS scalars and unreduced scalars" {
    const gen = G1.GENERATOR;
    const v2_y: u256 = @intCast(curve_parameters.G1_SCALAR.lattice_basis[1].y);
    const fr = curve_parameters.FR_MOD;

    // ceil(m * FR_MOD / v2.y) yields negative k2 in GLS decomposition.
    var m: u512 = 1;
    while (m <= 10) : (m += 1) {
        const k: u256 = @intCast((m * @as(u512, fr) + v2_y - 1) / v2_y);
        const decomp = G1.decomposeScalar(k);
        const signed_k1: i512 = if (decomp.k1_neg) -@as(i512, decomp.k1) else @as(i512, decomp.k1);
        const signed_k2: i512 = if (decomp.k2_neg) -@as(i512, decomp.k2) else @as(i512, decomp.k2);
        try std.testing.expectEqual(@as(i512, @intCast(k)), @mod(signed_k1 - @as(i512, curve_parameters.G1_SCALAR.lambda) * signed_k2, fr));

        const got = gen.mulByInt(k, curve_parameters.G1_SCALAR.window_size);
        const expected = naiveDoubleAndAdd(&gen, k);
        try std.testing.expect(got.equal(&expected));
    }

    // Also verify scalar == 0, FR_MOD, FR_MOD - 1, and unreduced scalar > FR_MOD.
    const edge_scalars = [_]u256{ 0, 1, fr - 1, fr, fr + 7, std.math.maxInt(u256) };
    for (edge_scalars) |s| {
        const got = gen.mulByInt(s, curve_parameters.G1_SCALAR.window_size);
        const expected = naiveDoubleAndAdd(&gen, s);
        try std.testing.expect(got.equal(&expected));
    }
}
