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

const CUBE_ROOT_MONT: FpMont = FpMont.init(curve_parameters.G1_SCALAR.cube_root);
const THREE_MONT: FpMont = FpMont.init(3);

pub const Affine = struct {
    x: FpMont,
    y: FpMont,
};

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

/// Fast curve check for affine points (Z == 1): y^2 == x^3 + 3 (1M + 2S).
pub inline fn isOnCurveAffine(x: *const FpMont, y: *const FpMont) bool {
    const y_sq = y.square();
    const x_cu = x.square().mul(x);
    const rhs = x_cu.add(&THREE_MONT);
    return y_sq.equal(&rhs);
}

/// Direct affine chord-and-tangent addition for two non-infinity affine points.
/// Uses 2M + 2S + 1 inv instead of 20 field ops + 1 inv through Jacobian coordinates.
pub fn addAffine(x1: FpMont, y1: FpMont, x2: FpMont, y2: FpMont) G1 {
    if (x1.equal(&x2)) {
        if (!y1.equal(&y2) or y1.value == 0) {
            return INFINITY;
        }
        // Doubling: lambda = 3*x1^2 / (2*y1)
        const num = x1.square().mulBySmallInt(3);
        const den_inv = y1.double().inv() catch return INFINITY;
        const lambda = num.mul(&den_inv);
        const x3 = lambda.square().sub(&x1.double());
        const y3 = lambda.mul(&x1.sub(&x3)).sub(&y1);
        return .{ .x = x3, .y = y3, .z = FpMont.ONE };
    }
    const dx = x2.sub(&x1);
    const dy = y2.sub(&y1);
    const dx_inv = dx.inv() catch return INFINITY;
    const lambda = dy.mul(&dx_inv);
    const x3 = lambda.square().sub(&x1).sub(&x2);
    const y3 = lambda.mul(&x1.sub(&x3)).sub(&y1);
    return .{ .x = x3, .y = y3, .z = FpMont.ONE };
}

pub fn toAffine(self: *const G1) G1 {
    if (self.isInfinity()) {
        return INFINITY;
    }
    if (self.z.equal(&FpMont.ONE)) {
        return self.*;
    }
    // z cannot be zero here since we checked isInfinity above
    // If inv() fails, it means z is zero which violates the invariant
    const z_inv = self.z.inv() catch |err| {
        std.debug.panic("G2.toAffine: z inversion failed (z should not be zero): {}", .{err});
    };
    const z_inv_sq = z_inv.square();
    const z_inv_cubed = z_inv_sq.mul(&z_inv);

    return G1{
        .x = self.x.mul(&z_inv_sq),
        .y = self.y.mul(&z_inv_cubed),
        .z = FpMont.ONE,
    };
}

pub fn isOnCurve(self: *const G1) bool {
    if (self.isInfinity()) return true;
    if (self.z.equal(&FpMont.ONE)) return isOnCurveAffine(&self.x, &self.y);

    // BN254 Jacobian equation: Y² = X³ + 3Z⁶
    const y_squared = self.y.square();
    const x_cubed = self.x.square().mul(&self.x);
    const z_squared = self.z.square();
    const z_sixth = z_squared.square().mul(&z_squared);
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
    if (self.isInfinity() or self.y.value == 0) {
        return INFINITY;
    }
    // Compute intermediate values (3M + 4S for a = 0 curve y^2 = x^3 + 3)
    const X_squared = self.x.square(); // X²
    const Y_squared = self.y.square(); // Y²
    const Y_fourth = Y_squared.square(); // Y⁴

    // S = 4XY²
    const S = self.x.mul(&Y_squared).mulBySmallInt(4);

    // M = 3X²
    const M = X_squared.mulBySmallInt(3);

    // X' = M² - 2S
    const M_squared = M.square();
    const two_S = S.double();
    const x_result = M_squared.sub(&two_S);

    // Y' = M(S - X') - 8Y⁴
    const S_minus_X = S.sub(&x_result);
    const eight_Y_fourth = Y_fourth.mulBySmallInt(8);
    const y_result = M.mul(&S_minus_X).sub(&eight_Y_fourth);

    // Z' = 2YZ
    const z_result = self.y.mul(&self.z).double();

    return G1{ .x = x_result, .y = y_result, .z = z_result };
}

pub fn doubleAssign(self: *G1) void {
    self.* = self.double();
}

/// Mixed Jacobian + Affine addition (7M + 4S vs 12M + 4S for full Jacobian add).
pub fn addMixed(self: *const G1, ax: *const FpMont, ay: *const FpMont) G1 {
    if (self.isInfinity()) {
        return .{ .x = ax.*, .y = ay.*, .z = FpMont.ONE };
    }
    const z1z1 = self.z.square();
    const u_2 = ax.mul(&z1z1);
    const s_2 = ay.mul(&self.z).mul(&z1z1);
    const h = u_2.sub(&self.x);
    const r = s_2.sub(&self.y);
    if (h.value == 0) {
        if (r.value == 0) return self.double();
        return INFINITY;
    }
    const hh = h.square();
    const hhh = h.mul(&hh);
    const v = self.x.mul(&hh);
    const x3 = r.square().sub(&hhh).sub(&v.double());
    const y3 = r.mul(&v.sub(&x3)).sub(&self.y.mul(&hhh));
    const z3 = self.z.mul(&h);
    return .{ .x = x3, .y = y3, .z = z3 };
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
    return G1{
        .x = self.x.mul(&CUBE_ROOT_MONT),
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

pub fn decomposeScalar(scalar: u256) scalar_decomposition {
    const r_mod = curve_parameters.FR_MOD;
    const k: i512 = @intCast(scalar % r_mod);
    const basis = curve_parameters.G1_SCALAR.lattice_basis;
    const v1 = basis[0];
    const v2 = basis[1];

    const c1 = @divTrunc(@as(i512, v2.y) * k, r_mod);
    const c2 = @divTrunc(@as(i512, v1.y) * k, r_mod);

    const k1 = k - c1 * @as(i512, v1.x) - c2 * @as(i512, v2.x);
    const k2 = c1 * -@as(i512, v1.y) + c2 * @as(i512, v2.y);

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

/// Batch-normalize `size` Jacobian table points into affine coordinates using
/// Montgomery's trick (1 field inversion + 3*(size-1) muls).
fn batchNormalizeTable(comptime size: usize, pts: *const [size]G1) [size]Affine {
    var prods: [size]FpMont = undefined;
    var acc = FpMont.ONE;
    for (0..size) |i| {
        const z = if (pts[i].z.value == 0) FpMont.ONE else pts[i].z;
        acc = acc.mul(&z);
        prods[i] = acc;
    }
    var inv_acc = acc.inv() catch FpMont.ONE;
    var out: [size]Affine = undefined;
    var i: usize = size;
    while (i > 0) {
        i -= 1;
        const z_inv = if (i == 0) inv_acc else inv_acc.mul(&prods[i - 1]);
        const z = if (pts[i].z.value == 0) FpMont.ONE else pts[i].z;
        inv_acc = inv_acc.mul(&z);
        const z_inv_sq = z_inv.square();
        const z_inv_cu = z_inv_sq.mul(&z_inv);
        out[i] = .{
            .x = pts[i].x.mul(&z_inv_sq),
            .y = pts[i].y.mul(&z_inv_cu),
        };
    }
    return out;
}

// This uses GLS in wNAF with batch-normalized affine tables and mixed additions:
// k ≡ s1*k1 - λ*(s2*k2) (mod FR_MOD) with s1, s2 in {-1, +1}. Shamir's trick
// shares the doublings between both halves.
pub fn mulByInt(self: *const G1, scalar: u256, window_size: comptime_int) G1 {
    const reduced = if (scalar >= curve_parameters.FR_MOD) scalar % curve_parameters.FR_MOD else scalar;
    if (self.isInfinity() or reduced == 0) return INFINITY;
    if (reduced == 1) return self.*;

    const decomposition = decomposeScalar(reduced);
    const wnaf_k1 = wnaf(window_size, u128, decomposition.k1);
    const wnaf_k2 = wnaf(window_size, u128, decomposition.k2);

    const table_size = 1 << (window_size - 2);
    const p_base = if (decomposition.k1_neg) self.neg() else self.*;
    const p_jac = p_base.createTable(table_size);
    const p_aff = batchNormalizeTable(table_size, &p_jac);

    // Derive the affine table of -s2*phi(P) from the table of s1*P: one
    // multiplication per entry and no point additions.
    const flip_y = decomposition.k1_neg == decomposition.k2_neg;
    var q_aff: [table_size]Affine = undefined;
    for (&q_aff, &p_aff) |*q, *p| {
        q.* = .{ .x = p.x.mul(&CUBE_ROOT_MONT), .y = if (flip_y) p.y.neg() else p.y };
    }

    var result = INFINITY;
    var started = false;

    // wnaf(w, u128, k) has 129 digits (indices 0..128) for carry-out.
    var i: usize = wnaf_k1.len;
    while (i > 0) {
        i -= 1;
        const k1_bit = wnaf_k1[i];
        const k2_bit = wnaf_k2[i];
        if (started) {
            result = result.double();
        } else if (k1_bit == 0 and k2_bit == 0) {
            continue;
        }

        if (k1_bit != 0) {
            const index = @abs(k1_bit) >> 1;
            const pt = p_aff[index];
            const y = if (k1_bit < 0) pt.y.neg() else pt.y;
            result = result.addMixed(&pt.x, &y);
            started = true;
        }
        if (k2_bit != 0) {
            const index = @abs(k2_bit) >> 1;
            const pt = q_aff[index];
            const y = if (k2_bit < 0) pt.y.neg() else pt.y;
            result = result.addMixed(&pt.x, &y);
            started = true;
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

test "G1 affine and mixed addition match the general formula" {
    const generator = curve_parameters.G1_GENERATOR;
    var points: [6]G1 = undefined;
    for (&points, [_]u256{ 1, 2, 3, 7, curve_parameters.FR_MOD - 1, 0xdeadbeefcafebabe }) |*point, scalar| {
        point.* = naiveDoubleAndAdd(&generator, scalar).toAffine();
    }
    for (&points) |*a| for (&points) |*b| {
        // The pairs include a == b and a == -b.
        const expected = a.add(b);
        try std.testing.expect(addAffine(a.x, a.y, b.x, b.y).equal(&expected));
        try std.testing.expect(a.addMixed(&b.x, &b.y).equal(&expected));
        // The left operand need not be affine.
        const jacobian = a.double().add(a);
        try std.testing.expect(jacobian.addMixed(&b.x, &b.y).equal(&jacobian.add(b)));
        try std.testing.expect(INFINITY.addMixed(&b.x, &b.y).equal(b));
    };
}

test "G1.mulByInt matches double-and-add for random points, scalars, and windows" {
    var prng = std.Random.DefaultPrng.init(0x6715);
    const rand = prng.random();
    for (0..32) |_| {
        const point = naiveDoubleAndAdd(&curve_parameters.G1_GENERATOR, rand.int(u256));
        const scalar = rand.int(u256);
        const expected = naiveDoubleAndAdd(&point, scalar);
        inline for (.{ 2, 3, 4, 5, 6 }) |window| {
            try std.testing.expect(point.mulByInt(scalar, window).equal(&expected));
        }
    }
}
