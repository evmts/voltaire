//! Modular Exponentiation (ModExp)
//!
//! Computes base^exponent mod modulus for arbitrary-precision integers.
//! Used in Ethereum precompile 0x05 and RSA-style cryptographic operations.
//!
//! WARNING: UNAUDITED - Custom cryptographic implementation that has NOT been security audited.
//! This implementation is provided for educational/testing purposes only.
//! DO NOT USE IN PRODUCTION without proper security audit and testing.
//!
//! ## Overview
//! Modular exponentiation is a fundamental operation in public-key cryptography,
//! computing (base^exponent) mod modulus efficiently for large numbers.
//!
//! ## Algorithm
//! Uses square-and-multiply algorithm (binary exponentiation):
//! - Time complexity: O(log(exponent) * cost_of_multiplication)
//! - Space complexity: O(size_of_modulus)
//! - Handles arbitrary-precision integers
//!
//! ## Usage
//! ```zig
//! const std = @import("std");
//! const ModExp = @import("crypto").ModExp;
//!
//! pub fn main() !void {
//!     const allocator = std.heap.page_allocator;
//!     const result = try ModExp.modexp(allocator, &.{3}, &.{10}, &.{13});
//!     defer allocator.free(result);
//!     std.debug.assert(result[0] == 3); // 3^10 mod 13 = 3
//! }
//! ```
//!
//! ## Security Considerations
//! - Unaudited custom implementation
//! - Potential timing attacks in big integer operations
//! - Unvalidated against side-channel vulnerabilities
//! - Custom algorithms may have edge case bugs
//! - Memory safety not guaranteed under all conditions
//! - Use audited libraries (GMP, OpenSSL) in production
//!
//! ## Ethereum Context
//! - Precompile 0x05: ModExp for RSA verification
//! - EIP-198: Big integer modular exponentiation
//! - Gas cost scales with input sizes
//!
//! ## References
//! - [EIP-198](https://eips.ethereum.org/EIPS/eip-198) - ModExp precompile

const std = @import("std");
const constant_time = @import("constant_time.zig");

/// Error set for modular exponentiation operations
pub const ModExpError = error{
    DivisionByZero,
    InvalidInput,
    AllocationFailed,
    NotImplemented,
    OutOfMemory,
    InvalidBase,
    InvalidCharacter,
    NoSpaceLeft,
    InvalidLength,
};

/// ⚠️ UNAUDITED - NOT SECURITY AUDITED ⚠️
/// Performs modular exponentiation: base^exponent mod modulus
/// WARNING: This is a custom crypto implementation that has not been security audited.
/// May be vulnerable to timing attacks and other side-channel attacks.
/// Do not use in production without proper security review.
///
/// @param allocator Memory allocator for big integer operations
/// @param base_bytes Base value as big-endian bytes
/// @param exp_bytes Exponent value as big-endian bytes
/// @param mod_bytes Modulus value as big-endian bytes
/// @param output Output buffer (must be at least mod_bytes.len)
pub fn unauditedModexp(allocator: std.mem.Allocator, base_bytes: []const u8, exp_bytes: []const u8, mod_bytes: []const u8, output: []u8) ModExpError!void {
    // Clear output first
    @memset(output, 0);

    // Check for zero modulus
    if (mod_bytes.len == 0 or unaudited_isZero(mod_bytes)) {
        return ModExpError.DivisionByZero;
    }

    // Handle special cases
    if (exp_bytes.len == 0 or unaudited_isZero(exp_bytes)) {
        // exp = 0, result = 1 mod modulus. For modulus == 1 this is 0.
        if (output.len > 0 and !unaudited_isOne(mod_bytes)) output[output.len - 1] = 1;
        return;
    }

    if (base_bytes.len == 0 or unaudited_isZero(base_bytes)) {
        // base = 0, result = 0 (already cleared)
        return;
    }

    // For simplicity, handle small numbers directly
    if (base_bytes.len <= 8 and exp_bytes.len <= 8 and mod_bytes.len <= 8) {
        const base = unaudited_bytesToU64(base_bytes);
        const exp = unaudited_bytesToU64(exp_bytes);
        const mod = unaudited_bytesToU64(mod_bytes);

        if (mod == 0) return ModExpError.DivisionByZero;

        var result: u64 = 1;
        var base_mod = base % mod;
        var exp_remaining = exp;

        // Square and multiply algorithm
        while (exp_remaining > 0) {
            if (exp_remaining & 1 == 1) {
                result = mulModU64(result, base_mod, mod);
            }
            base_mod = mulModU64(base_mod, base_mod, mod);
            exp_remaining >>= 1;
        }

        // Write result to output (big-endian)
        const result_bytes = @min(output.len, 8);
        var i: usize = 0;
        while (i < result_bytes) : (i += 1) {
            const shift: u6 = @intCast((result_bytes - 1 - i) * 8);
            output[output.len - result_bytes + i] = @intCast((result >> shift) & 0xFF);
        }
        return;
    }

    // Fast Montgomery CIOS + 4-bit fixed-window path for odd moduli up to 4096 bits (zero heap allocs)
    const mod_trimmed = trimLeadingZeros(mod_bytes);
    if (mod_trimmed.len > 0 and (mod_trimmed[mod_trimmed.len - 1] & 1) == 1 and mod_trimmed.len <= MONT_MAX_LIMBS * 8) {
        const exp_trimmed = trimLeadingZeros(exp_bytes);
        const base_trimmed = trimLeadingZeros(base_bytes);
        if (mod_trimmed.len == 1 and mod_trimmed[0] == 1) return; // anything mod 1 == 0
        modexpMontgomeryOdd(base_trimmed, exp_trimmed, mod_trimmed, output);
        return;
    }

    // For larger or even numbers, use big integer implementation
    const Managed = std.math.big.int.Managed;

    // Initialize big integers
    var base = try Managed.init(allocator);
    defer base.deinit();
    var exp = try Managed.init(allocator);
    defer exp.deinit();
    var mod = try Managed.init(allocator);
    defer mod.deinit();

    // Parse inputs from big-endian bytes
    try readBigEndian(&base, base_bytes);
    try readBigEndian(&exp, exp_bytes);
    try readBigEndian(&mod, mod_bytes);

    // Check if modulus is zero
    var zero = try Managed.init(allocator);
    defer zero.deinit();
    try zero.set(0);
    if (mod.eql(zero)) {
        return ModExpError.DivisionByZero;
    }

    // Perform modular exponentiation using square-and-multiply
    var result = try Managed.init(allocator);
    defer result.deinit();
    try result.set(1); // result = 1

    var base_mod = try Managed.init(allocator);
    defer base_mod.deinit();

    // base_mod = base % mod
    var quotient = try Managed.init(allocator);
    defer quotient.deinit();
    try quotient.divFloor(&base_mod, &base, &mod);

    // Temporary variables for operations
    var temp = try Managed.init(allocator);
    defer temp.deinit();
    var exp_copy = try exp.clone();
    defer exp_copy.deinit();

    // Square and multiply algorithm
    while (!exp_copy.eql(zero)) {
        // Check if exp is odd (exp & 1 == 1)
        if (exp_copy.isOdd()) {
            // result = (result * base_mod) % mod
            try temp.mul(&result, &base_mod);
            try quotient.divFloor(&result, &temp, &mod);
        }

        // base_mod = (base_mod * base_mod) % mod
        try temp.sqr(&base_mod);
        try quotient.divFloor(&base_mod, &temp, &mod);

        // exp >>= 1
        try exp_copy.shiftRight(&exp_copy, 1);
    }

    // Write result to output (big-endian)
    try writeBigEndian(&result, output);
}

fn mulModU64(lhs: u64, rhs: u64, modulus: u64) u64 {
    return @intCast((@as(u128, lhs) * @as(u128, rhs)) % @as(u128, modulus));
}

const MONT_MAX_LIMBS: usize = 64; // Up to 4096-bit moduli on the stack (zero heap alloc)

fn trimLeadingZeros(bytes: []const u8) []const u8 {
    var i: usize = 0;
    while (i < bytes.len and bytes[i] == 0) : (i += 1) {}
    return bytes[i..];
}

fn loadLimbsBE(bytes: []const u8, out: []u64) void {
    @memset(out, 0);
    var limb_idx: usize = 0;
    var pos: usize = bytes.len;
    while (pos > 0 and limb_idx < out.len) : (limb_idx += 1) {
        const chunk_len = @min(pos, 8);
        const start = pos - chunk_len;
        var val: u64 = 0;
        for (bytes[start..pos]) |b| {
            val = (val << 8) | b;
        }
        out[limb_idx] = val;
        pos = start;
    }
}

fn limbsGte(a: []const u64, b: []const u64) bool {
    var i: usize = a.len;
    while (i > 0) {
        i -= 1;
        if (a[i] != b[i]) return a[i] > b[i];
    }
    return true;
}

fn limbsSubInPlace(a: []u64, b: []const u64) void {
    var borrow: u1 = 0;
    for (0..a.len) |i| {
        const s1 = @subWithOverflow(a[i], b[i]);
        const s2 = @subWithOverflow(s1[0], borrow);
        a[i] = s2[0];
        borrow = s1[1] | s2[1];
    }
}

fn limbsDoubleMod(a: []u64, m: []const u64) void {
    var carry: u1 = 0;
    for (0..a.len) |i| {
        const next_carry: u1 = @truncate(a[i] >> 63);
        a[i] = (a[i] << 1) | carry;
        carry = next_carry;
    }
    if (carry != 0 or limbsGte(a, m)) {
        limbsSubInPlace(a, m);
    }
}

fn limbsAddMod(a: []u64, b: []const u64, m: []const u64) void {
    var carry: u1 = 0;
    for (0..a.len) |i| {
        const s1 = @addWithOverflow(a[i], b[i]);
        const s2 = @addWithOverflow(s1[0], carry);
        a[i] = s2[0];
        carry = s1[1] | s2[1];
    }
    if (carry != 0 or limbsGte(a, m)) {
        limbsSubInPlace(a, m);
    }
}

/// Symmetric 4-limb Montgomery squaring: out = a^2 * R^{-1} mod m (10 sq muls + 16 redc muls = 26 vs 32).
inline fn montSqr4(out: *[4]u64, a: *const [4]u64, m: *const [4]u64, n0_prime: u64) void {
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

    // Double cross products
    const r7: u64 = r6 >> 63;
    r6 = (r6 << 1) | (r5 >> 63);
    r5 = (r5 << 1) | (r4 >> 63);
    r4 = (r4 << 1) | (r3 >> 63);
    r3 = (r3 << 1) | (r2 >> 63);
    r2 = (r2 << 1) | (r1 >> 63);
    r1 = r1 << 1;

    // Add diagonal squares (4 muls)
    var w: [9]u64 = undefined;
    var s = a0 * a0;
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

    s = @as(u128, r7) + carry;
    w[7] = @truncate(s);
    w[8] = @truncate(s >> 64);

    // 4-step Montgomery reduction on 9-limb product (branchless unrolled carry)
    inline for (0..4) |i| {
        const u: u128 = w[i] *% n0_prime;
        var c: u128 = (@as(u128, w[i]) + u * @as(u128, m[0])) >> 64;
        inline for (1..4) |j| {
            const sum = @as(u128, w[i + j]) + u * @as(u128, m[j]) + c;
            w[i + j] = @truncate(sum);
            c = sum >> 64;
        }
        inline for (i + 4..9) |idx| {
            const sum = @as(u128, w[idx]) + c;
            w[idx] = @truncate(sum);
            c = sum >> 64;
        }
    }

    out.* = w[4..8].*;
    if (w[8] != 0 or limbsGte(out, m)) {
        limbsSubInPlace(out, m);
    }
}

/// Register-resident comptime-unrolled Montgomery CIOS for fixed limb count N.
fn montMulFixed(comptime N: usize, out: *[N]u64, a: *const [N]u64, b: *const [N]u64, m: *const [N]u64, n0_prime: u64) void {
    var t: [N + 2]u64 = @splat(0);

    inline for (0..N) |i| {
        var carry: u128 = 0;
        const ai: u128 = a[i];
        inline for (0..N) |j| {
            const prod = @as(u128, t[j]) + ai * @as(u128, b[j]) + carry;
            t[j] = @truncate(prod);
            carry = prod >> 64;
        }
        const sum1 = @as(u128, t[N]) + carry;
        t[N] = @truncate(sum1);
        t[N + 1] = @truncate(sum1 >> 64);

        const u: u128 = t[0] *% n0_prime;
        var carry2: u128 = (@as(u128, t[0]) + u * @as(u128, m[0])) >> 64;
        inline for (1..N) |j| {
            const prod = @as(u128, t[j]) + u * @as(u128, m[j]) + carry2;
            t[j - 1] = @truncate(prod);
            carry2 = prod >> 64;
        }
        const sum2 = @as(u128, t[N]) + carry2;
        t[N - 1] = @truncate(sum2);
        t[N] = t[N + 1] + @as(u64, @truncate(sum2 >> 64));
    }

    if (t[N] != 0 or limbsGte(t[0..N], m)) {
        limbsSubInPlace(t[0..N], m);
    }
    out.* = t[0..N].*;
}

/// Montgomery CIOS multiplication: out = a * b * R^{-1} mod m, where n = m.len.
/// Valid for any a < R = 2^(64*n) and b < m (produces canonical result in [0, m - 1]).
fn montMul(out: []u64, a: []const u64, b: []const u64, m: []const u64, n0_prime: u64) void {
    const n = m.len;
    if (n == 4) {
        montMulFixed(4, out[0..4], a[0..4], b[0..4], m[0..4], n0_prime);
        return;
    }
    var t: [MONT_MAX_LIMBS + 2]u64 = undefined;
    @memset(t[0 .. n + 2], 0);

    for (0..n) |i| {
        var carry: u128 = 0;
        const ai: u128 = a[i];
        for (0..n) |j| {
            const prod = @as(u128, t[j]) + ai * @as(u128, b[j]) + carry;
            t[j] = @truncate(prod);
            carry = prod >> 64;
        }
        const sum1 = @as(u128, t[n]) + carry;
        t[n] = @truncate(sum1);
        t[n + 1] = @truncate(sum1 >> 64);

        const u: u128 = t[0] *% n0_prime;
        var carry2: u128 = (@as(u128, t[0]) + u * @as(u128, m[0])) >> 64;
        for (1..n) |j| {
            const prod = @as(u128, t[j]) + u * @as(u128, m[j]) + carry2;
            t[j - 1] = @truncate(prod);
            carry2 = prod >> 64;
        }
        const sum2 = @as(u128, t[n]) + carry2;
        t[n - 1] = @truncate(sum2);
        t[n] = t[n + 1] + @as(u64, @truncate(sum2 >> 64));
    }

    if (t[n] != 0 or limbsGte(t[0..n], m)) {
        limbsSubInPlace(t[0..n], m);
    }
    @memcpy(out, t[0..n]);
}

/// Stack-only Montgomery CIOS + 4-bit fixed-window modular exponentiation for odd moduli <= 4096 bits.
fn modexpMontgomeryOdd(
    base_trimmed: []const u8,
    exp_trimmed: []const u8,
    mod_trimmed: []const u8,
    output: []u8,
) void {
    const n: usize = (mod_trimmed.len + 7) / 8;
    var m_buf: [MONT_MAX_LIMBS]u64 = undefined;
    const m = m_buf[0..n];
    loadLimbsBE(mod_trimmed, m);

    // n0_prime = -m[0]^{-1} mod 2^64 (Newton-Raphson)
    var inv: u64 = 1;
    inline for (0..6) |_| {
        inv *%= 2 -% m[0] *% inv;
    }
    const n0_prime: u64 = 0 -% inv;

    // Step 1: Compute R mod m = 2^(64*n) mod m
    // Start with (2^bitlen - m) < m, then double (64*n - bitlen) times (<= 63 doublings).
    const leading_zeros: u6 = @intCast(@clz(m[n - 1]));
    var r_mod_m_buf: [MONT_MAX_LIMBS]u64 = undefined;
    const r_mod_m = r_mod_m_buf[0..n];
    // Compute 2^(64*n - leading_zeros) - m
    var borrow: u1 = 0;
    for (0..n) |i| {
        const s = @subWithOverflow(@as(u64, 0), m[i]);
        const s2 = @subWithOverflow(s[0], borrow);
        r_mod_m[i] = s2[0];
        borrow = s[1] | s2[1];
    }
    if (leading_zeros > 0) {
        const mask: u64 = (@as(u64, 1) << @intCast(@as(u7, 64) - leading_zeros)) - 1;
        r_mod_m[n - 1] &= mask;
        for (0..leading_zeros) |_| {
            limbsDoubleMod(r_mod_m, m);
        }
    }

    // Step 2: Compute R^2 mod m via Montgomery exponentiation of (2^64 * R mod m)^n
    var step_buf: [MONT_MAX_LIMBS]u64 = undefined;
    const step = step_buf[0..n];
    @memcpy(step, r_mod_m);
    for (0..64) |_| {
        limbsDoubleMod(step, m);
    }
    var r2_buf: [MONT_MAX_LIMBS]u64 = undefined;
    const r2 = r2_buf[0..n];
    @memcpy(r2, r_mod_m);
    var tmp_buf: [MONT_MAX_LIMBS]u64 = undefined;
    const tmp = tmp_buf[0..n];
    var rem_n = n;
    while (rem_n > 0) {
        if ((rem_n & 1) == 1) {
            montMul(tmp, r2, step, m, n0_prime);
            @memcpy(r2, tmp);
        }
        rem_n >>= 1;
        if (rem_n > 0) {
            montMul(tmp, step, step, m, n0_prime);
            @memcpy(step, tmp);
        }
    }

    // Step 3: Reduce base_trimmed mod m and convert to Montgomery form (base * R mod m).
    // CIOS montMul(tmp, r2) accepts any tmp < R = 2^(64*n) because r2 < m, producing
    // canonical (tmp * R mod m) in [0, m - 1] with zero pre-reduction loops.
    var base_mont_buf: [MONT_MAX_LIMBS]u64 = undefined;
    const base_mont = base_mont_buf[0..n];
    const chunk_bytes = n * 8;
    if (base_trimmed.len <= chunk_bytes) {
        loadLimbsBE(base_trimmed, tmp);
        montMul(base_mont, tmp, r2, m, n0_prime);
    } else {
        // Multi-chunk Horner reduction in base 2^(64*n) = R:
        // base_mont holds (partial_base * R mod m); each chunk multiplies by R and adds chunk*R.
        @memset(base_mont, 0);
        const first_len = base_trimmed.len % chunk_bytes;
        var off: usize = 0;
        if (first_len > 0) {
            loadLimbsBE(base_trimmed[0..first_len], tmp);
            montMul(base_mont, tmp, r2, m, n0_prime);
            off = first_len;
        }
        var chunk_mont_buf: [MONT_MAX_LIMBS]u64 = undefined;
        const chunk_mont = chunk_mont_buf[0..n];
        while (off < base_trimmed.len) : (off += chunk_bytes) {
            // base_mont *= R mod m  <=>  montMul(base_mont, R^2 mod m)
            montMul(tmp, base_mont, r2, m, n0_prime);
            @memcpy(base_mont, tmp);

            loadLimbsBE(base_trimmed[off .. off + chunk_bytes], tmp);
            montMul(chunk_mont, tmp, r2, m, n0_prime);
            limbsAddMod(base_mont, chunk_mont, m);
        }
    }

    // Step 4: Exponentiation
    var acc_buf: [MONT_MAX_LIMBS]u64 = undefined;
    const acc = acc_buf[0..n];
    if (n == 4 and exp_trimmed.len > 4) {
        // Dedicated 4-limb 4-bit window path with pointer-passed symmetric montSqr4
        const m4: *const [4]u64 = m[0..4];
        const base4: *const [4]u64 = base_mont[0..4];
        var tbl4: [16][4]u64 = undefined;
        tbl4[0] = r_mod_m[0..4].*;
        tbl4[1] = base4.*;
        for (2..16) |k| {
            montMulFixed(4, &tbl4[k], &tbl4[k - 1], base4, m4, n0_prime);
        }

        var acc4: [4]u64 = tbl4[0];
        var tmp4: [4]u64 = undefined;
        var started = false;
        for (exp_trimmed) |byte| {
            inline for (.{ @as(u4, @truncate(byte >> 4)), @as(u4, @truncate(byte & 0x0f)) }) |nib| {
                if (!started) {
                    if (nib != 0) {
                        acc4 = tbl4[nib];
                        started = true;
                    }
                } else {
                    montSqr4(&tmp4, &acc4, m4, n0_prime);
                    montSqr4(&acc4, &tmp4, m4, n0_prime);
                    montSqr4(&tmp4, &acc4, m4, n0_prime);
                    montSqr4(&acc4, &tmp4, m4, n0_prime);
                    if (nib != 0) {
                        montMulFixed(4, &tmp4, &acc4, &tbl4[nib], m4, n0_prime);
                        acc4 = tmp4;
                    }
                }
            }
        }
        acc[0..4].* = acc4;
    } else if (exp_trimmed.len <= 4) {
        var exp_u32: u32 = 0;
        for (exp_trimmed) |b| exp_u32 = (exp_u32 << 8) | b;
        const top_bit: u5 = @intCast(31 - @clz(exp_u32));
        @memcpy(acc, base_mont);
        var bit: u5 = top_bit;
        while (bit > 0) {
            bit -= 1;
            if (n == 4) {
                var tmp4: [4]u64 = undefined;
                montSqr4(&tmp4, acc[0..4], m[0..4], n0_prime);
                acc[0..4].* = tmp4;
            } else {
                montMul(tmp, acc, acc, m, n0_prime);
                @memcpy(acc, tmp);
            }
            if (((exp_u32 >> bit) & 1) != 0) {
                montMul(tmp, acc, base_mont, m, n0_prime);
                @memcpy(acc, tmp);
            }
        }
    } else {
        var tbl: [16][MONT_MAX_LIMBS]u64 = undefined;
        @memcpy(tbl[0][0..n], r_mod_m);
        @memcpy(tbl[1][0..n], base_mont);
        for (2..16) |k| {
            montMul(tbl[k][0..n], tbl[k - 1][0..n], base_mont, m, n0_prime);
        }

        var started = false;
        for (exp_trimmed) |byte| {
            inline for (.{ @as(u4, @truncate(byte >> 4)), @as(u4, @truncate(byte & 0x0f)) }) |nib| {
                if (!started) {
                    if (nib != 0) {
                        @memcpy(acc, tbl[nib][0..n]);
                        started = true;
                    }
                } else {
                    inline for (0..4) |_| {
                        montMul(tmp, acc, acc, m, n0_prime);
                        @memcpy(acc, tmp);
                    }
                    if (nib != 0) {
                        montMul(tmp, acc, tbl[nib][0..n], m, n0_prime);
                        @memcpy(acc, tmp);
                    }
                }
            }
        }
    }

    // Step 5: Convert out of Montgomery form (multiply by 1)
    var one_buf: [MONT_MAX_LIMBS]u64 = undefined;
    const one = one_buf[0..n];
    @memset(one, 0);
    one[0] = 1;
    montMul(tmp, acc, one, m, n0_prime);

    // Write big-endian into output (output already zeroed by caller)
    var limb_idx: usize = 0;
    var out_pos: usize = output.len;
    while (out_pos > 0 and limb_idx < n) : (limb_idx += 1) {
        var v = tmp[limb_idx];
        var b: usize = 0;
        while (b < 8 and out_pos > 0) : (b += 1) {
            out_pos -= 1;
            output[out_pos] = @truncate(v);
            v >>= 8;
        }
    }
}

/// ⚠️ UNAUDITED - NOT SECURITY AUDITED ⚠️
/// Check if a byte array represents zero
/// SECURITY: Uses constant-time comparison to prevent timing attacks
pub fn unaudited_isZero(bytes: []const u8) bool {
    return constant_time.constantTimeIsZeroBytes(bytes);
}

fn unaudited_isOne(bytes: []const u8) bool {
    if (bytes.len == 0) return false;
    for (bytes[0 .. bytes.len - 1]) |byte| {
        if (byte != 0) return false;
    }
    return bytes[bytes.len - 1] == 1;
}

/// ⚠️ UNAUDITED - NOT SECURITY AUDITED ⚠️
/// Convert bytes to u64 (big-endian)
/// WARNING: May be vulnerable to timing attacks
pub fn unaudited_bytesToU64(bytes: []const u8) u64 {
    var result: u64 = 0;
    for (bytes) |byte| {
        result = (result << 8) | byte;
    }
    return result;
}

/// ⚠️ UNAUDITED - NOT SECURITY AUDITED ⚠️
/// Convert u64 to bytes (big-endian)
/// WARNING: May be vulnerable to timing attacks
pub fn unaudited_u64ToBytes(value: u64, output: []u8) void {
    const len = output.len;
    var i: usize = 0;
    while (i < len) : (i += 1) {
        const shift: u6 = @intCast((len - 1 - i) * 8);
        output[i] = @intCast((value >> shift) & 0xFF);
    }
}

/// Gas calculation constants (per EIP-198)
pub const GAS_QUADRATIC_THRESHOLD: usize = 64;
pub const GAS_LINEAR_THRESHOLD: usize = 1024;

fn clampU128ToU64(value: u128) u64 {
    const max_u64 = @as(u128, std.math.maxInt(u64));
    return if (value > max_u64) std.math.maxInt(u64) else @intCast(value);
}

fn mulDivToU64(lhs: u64, rhs: u64, divisor: u64) u64 {
    return clampU128ToU64((@as(u128, lhs) * @as(u128, rhs)) / @as(u128, divisor));
}

/// ⚠️ UNAUDITED - NOT SECURITY AUDITED ⚠️
/// Calculates multiplication complexity for gas cost
/// WARNING: Custom gas calculation logic not audited
pub fn unaudited_calculateMultiplicationComplexity(x: usize) u64 {
    const x128: u128 = @intCast(x);

    if (x <= GAS_QUADRATIC_THRESHOLD) {
        return clampU128ToU64(x128 * x128);
    } else if (x <= GAS_LINEAR_THRESHOLD) {
        // x^2/4 + 96*x - 3072
        return clampU128ToU64((x128 * x128) / 4 + 96 * x128 - 3072);
    } else {
        // x^2/16 + 480*x - 199680
        return clampU128ToU64((x128 * x128) / 16 + 480 * x128 - 199680);
    }
}

fn calculateEip2565MultiplicationComplexity(x: usize) u64 {
    const words = (@as(u128, @intCast(x)) + 7) / 8;
    return clampU128ToU64(words * words);
}

/// Bit length of the exponent head: the first `head_len` bytes of the
/// exponent, where `head_len = min(exp_len, 32)`.
///
/// `exp_bytes` may be shorter than `head_len` (call data that ends inside the
/// exponent). The missing trailing bytes are zeros, as EIP-198 right-pads
/// call data, so they still count toward the bit length of a non-zero head.
/// Bytes of `exp_bytes` past `head_len` are ignored.
fn exponentHeadBitLength(exp_bytes: []const u8, head_len: usize) u64 {
    std.debug.assert(head_len <= 32);
    const present = exp_bytes[0..@min(exp_bytes.len, head_len)];
    var leading_zeros: usize = 0;
    for (present) |byte| {
        if (byte != 0) break;
        leading_zeros += 1;
    }
    // Every present byte is zero and every absent byte is padding zero.
    if (leading_zeros == present.len) return 0;

    const first_non_zero = present[leading_zeros];
    const first_byte_bits: u64 = 8 - @as(u64, @intCast(@clz(first_non_zero)));
    return @as(u64, @intCast((head_len - leading_zeros - 1) * 8)) + first_byte_bits;
}

fn calculateModexpIterations(exp_len: usize, exp_bytes: []const u8, long_byte_cost: u64) u64 {
    const effective_head_len = @min(exp_len, 32);
    const head_bits = exponentHeadBitLength(exp_bytes, effective_head_len);
    const head_iterations = if (head_bits == 0) 0 else head_bits - 1;
    const adjusted = if (exp_len <= 32)
        head_iterations
    else
        clampU128ToU64(@as(u128, @intCast(exp_len - 32)) * long_byte_cost + head_iterations);
    return @max(adjusted, 1);
}

fn gasForkAtLeast(hardfork: anytype, target: @import("primitives").Hardfork) bool {
    return switch (@typeInfo(@TypeOf(hardfork))) {
        .@"enum" => hardfork.isAtLeast(target),
        .enum_literal => @as(@import("primitives").Hardfork, hardfork).isAtLeast(target),
        // Preserve the legacy marker API's Berlin gas schedule.
        else => @import("primitives").Hardfork.BERLIN.isAtLeast(target),
    };
}

/// ⚠️ UNAUDITED - NOT SECURITY AUDITED ⚠️
/// Calculates adjusted exponent length based on leading zeros
/// WARNING: Custom exponent length calculation not audited
pub fn unaudited_calculateAdjustedExponentLength(exp_len: usize, exp_bytes: []const u8) u64 {
    if (exp_len == 0) return 0;

    // Find first non-zero byte
    var leading_zeros: usize = 0;
    for (exp_bytes) |byte| {
        if (byte != 0) break;
        leading_zeros += 1;
    }

    // If all zeros, adjusted length is 0
    if (leading_zeros == exp_bytes.len) return 0;

    // Get the first non-zero byte and count its leading zero bits
    const first_non_zero = exp_bytes[leading_zeros];
    const bit_length = 8 - @clz(first_non_zero);

    // Adjusted length = (exp_len - leading_zeros - 1) * 8 + bit_length
    const adj_len = (exp_len - leading_zeros - 1) * 8 + bit_length;

    return @intCast(adj_len);
}

/// Public API wrapper for ModExp precompile
pub const ModExp = struct {
    /// ⚠️ UNAUDITED - NOT SECURITY AUDITED ⚠️
    /// Performs modular exponentiation and returns allocated result
    /// WARNING: Custom crypto implementation not audited
    pub fn modexp(allocator: std.mem.Allocator, base: []const u8, exp: []const u8, modulus: []const u8) ![]u8 {
        if (modulus.len == 0 or unaudited_isZero(modulus)) {
            return ModExpError.DivisionByZero;
        }

        // Allocate output buffer matching modulus length
        const output = try allocator.alloc(u8, modulus.len);
        errdefer allocator.free(output);

        // Call internal implementation
        try unauditedModexp(allocator, base, exp, modulus, output);

        return output;
    }

    /// ⚠️ UNAUDITED - NOT SECURITY AUDITED ⚠️
    /// Calculates MODEXP gas using EIP-198 before Berlin, EIP-2565 from Berlin,
    /// and EIP-7883 from Osaka. exp_bytes contains the right-padded exponent head
    /// (at most 32 bytes); exp_len is the full declared exponent length.
    /// Length bounds belong to the precompile. Costs saturate at maxInt(u64).
    /// WARNING: Custom gas calculation logic not audited
    pub fn calculateGas(
        base_len: usize,
        exp_len: usize,
        mod_len: usize,
        exp_bytes: []const u8,
        hardfork: anytype,
    ) u64 {
        // Calculate maximum length for multiplication complexity
        const max_len = @max(base_len, mod_len);
        const osaka = gasForkAtLeast(hardfork, .OSAKA);
        const iteration_count = calculateModexpIterations(exp_len, exp_bytes, if (osaka) 16 else 8);
        if (osaka) {
            const words = (@as(u128, @intCast(max_len)) + 7) / 8;
            const complexity = if (max_len <= 32) 16 else clampU128ToU64(2 * words * words);
            return @max(500, mulDivToU64(complexity, iteration_count, 1));
        }

        if (gasForkAtLeast(hardfork, .BERLIN)) {
            const mult_complexity = calculateEip2565MultiplicationComplexity(max_len);
            const gas_cost = mulDivToU64(mult_complexity, iteration_count, 3);
            return @max(200, gas_cost);
        }

        const mult_complexity = unaudited_calculateMultiplicationComplexity(max_len);
        return mulDivToU64(mult_complexity, iteration_count, 20);
    }
};

test "ModExp gas schedules match EIP-198, EIP-2565 and EIP-7883 boundaries" {
    const Hardfork = @import("primitives").Hardfork;
    const head = @as([32]u8, @splat(0xff));
    try std.testing.expectEqual(@as(u64, 13056), ModExp.calculateGas(32, 32, 32, &head, Hardfork.BYZANTIUM));
    try std.testing.expectEqual(@as(u64, 1360), ModExp.calculateGas(32, 32, 32, &head, Hardfork.PRAGUE));
    try std.testing.expectEqual(@as(u64, 4080), ModExp.calculateGas(32, 32, 32, &head, Hardfork.OSAKA));
    try std.testing.expectEqual(@as(u64, 12750), ModExp.calculateGas(33, 32, 33, &head, Hardfork.OSAKA));
    // EELS treats a zero exponent head's bit contribution as zero, including
    // long exponents: 16 * (33 - 32) iterations, not a negative bit contribution.
    try std.testing.expectEqual(@as(u64, 2048), ModExp.calculateGas(64, 33, 64, &.{0}, Hardfork.OSAKA));
    try std.testing.expectEqual(@as(u64, 34688), ModExp.calculateGas(64, 33, 64, &head, Hardfork.OSAKA));
}

test "ModExp gas right-pads an exponent shorter than its declared head" {
    const Hardfork = @import("primitives").Hardfork;

    // exp_len = 64 with one byte of exponent data: the 32-byte head is 0x01
    // followed by 31 padding zeros, so its bit length is 249, not 1.
    // iterations = 8 * (64 - 32) + (249 - 1) = 504; gas = 16 * 504 / 3.
    var padded = @as([32]u8, @splat(0));
    padded[0] = 0x01;
    try std.testing.expectEqual(@as(u64, 2688), ModExp.calculateGas(32, 64, 32, &padded, Hardfork.PRAGUE));
    try std.testing.expectEqual(@as(u64, 2688), ModExp.calculateGas(32, 64, 32, &.{0x01}, Hardfork.PRAGUE));
    try std.testing.expectEqual(@as(u64, 2688), ModExp.calculateGas(32, 64, 32, padded[0..7], Hardfork.PRAGUE));

    // The same holds when the declared length is at most 32 bytes.
    try std.testing.expectEqual(
        ModExp.calculateGas(32, 4, 32, &.{ 0x01, 0, 0, 0 }, Hardfork.BYZANTIUM),
        ModExp.calculateGas(32, 4, 32, &.{0x01}, Hardfork.BYZANTIUM),
    );

    // Bytes past the 32-byte head never change the head's bit length.
    const long = @as([31]u8, @splat(0)) ++ [_]u8{0x01} ++ @as([8]u8, @splat(0xff));
    try std.testing.expectEqual(
        ModExp.calculateGas(32, 40, 32, long[0..32], Hardfork.OSAKA),
        ModExp.calculateGas(32, 40, 32, &long, Hardfork.OSAKA),
    );

    // A zero head stays zero however short the data is.
    try std.testing.expectEqual(
        ModExp.calculateGas(64, 33, 64, &.{0}, Hardfork.OSAKA),
        ModExp.calculateGas(64, 33, 64, &.{}, Hardfork.OSAKA),
    );
}

test "modexp: base^0 mod m = 1" {
    const allocator = std.testing.allocator;

    const base = [_]u8{5};
    const exp = [_]u8{0};
    const mod = [_]u8{7};
    var output: [1]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);
    try std.testing.expectEqual(@as(u8, 1), output[0]);
}

test "modexp: 0^exp mod m = 0" {
    const allocator = std.testing.allocator;

    const base = [_]u8{0};
    const exp = [_]u8{5};
    const mod = [_]u8{7};
    var output: [1]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);
    try std.testing.expectEqual(@as(u8, 0), output[0]);
}

test "modexp: 2^3 mod 5 = 3" {
    const allocator = std.testing.allocator;

    const base = [_]u8{2};
    const exp = [_]u8{3};
    const mod = [_]u8{5};
    var output: [1]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);
    try std.testing.expectEqual(@as(u8, 3), output[0]);
}

test "modexp: division by zero" {
    const allocator = std.testing.allocator;

    const base = [_]u8{2};
    const exp = [_]u8{3};
    const mod = [_]u8{0};
    var output: [1]u8 = undefined;

    try std.testing.expectError(ModExpError.DivisionByZero, unauditedModexp(allocator, &base, &exp, &mod, &output));
}

/// Read big-endian bytes into a Managed big integer
fn readBigEndian(big: *std.math.big.int.Managed, bytes: []const u8) !void {
    if (bytes.len == 0) {
        try big.set(0);
        return;
    }

    // Convert bytes to hex string and use setString
    const hex_string = try std.fmt.allocPrint(big.allocator, "{X}", .{bytes});
    defer big.allocator.free(hex_string);

    try big.setString(16, hex_string);
}

/// Write a Managed big integer to big-endian bytes
fn writeBigEndian(big: *const std.math.big.int.Managed, output: []u8) !void {
    @memset(output, 0);

    // Check if the big integer is zero
    if (big.bitCountTwosComp() == 0) {
        return;
    }

    // Convert to hex string and then to bytes
    const hex_string = try big.toString(big.allocator, 16, .upper);
    defer big.allocator.free(hex_string);

    // Parse hex string back to bytes. Big-int formatting omits a leading zero
    // nibble, so pad odd-width values before hex decoding.
    const padded_hex = if (hex_string.len % 2 == 0) hex_string else blk: {
        const buf = try big.allocator.alloc(u8, hex_string.len + 1);
        buf[0] = '0';
        @memcpy(buf[1..], hex_string);
        break :blk buf;
    };
    defer if (padded_hex.ptr != hex_string.ptr) big.allocator.free(padded_hex);

    const hex_bytes = try big.allocator.alloc(u8, padded_hex.len / 2);
    defer big.allocator.free(hex_bytes);
    _ = try std.fmt.hexToBytes(hex_bytes, padded_hex);

    // Copy to output buffer (right-aligned)
    const copy_len = @min(output.len, hex_bytes.len);
    const offset = output.len - copy_len;
    @memcpy(output[offset..], hex_bytes[0..copy_len]);
}

test "modexp: large numbers - 2^255 mod 2^128" {
    const allocator = std.testing.allocator;

    // base = 2
    const base = [_]u8{2};

    // exp = 255
    const exp = [_]u8{0xFF};

    // mod = 2^128 = 0x100000000000000000000000000000000
    const mod = [_]u8{1} ++ (@as([16]u8, @splat(0)));

    var output: [17]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);

    // 2^255 is an exact multiple of 2^128; the remainder is zero.
    const expected: [17]u8 = @splat(0);

    try std.testing.expectEqualSlices(u8, &expected, &output);
}

test "modexp: large base and modulus" {
    const allocator = std.testing.allocator;

    // base = 0xDEADBEEFDEADBEEFDEADBEEFDEADBEEF (16 bytes)
    const base = @as(*const [(4) * 4]u8, @ptrCast(&@as([4][4]u8, @splat(.{ 0xDE, 0xAD, 0xBE, 0xEF })))).*;

    // exp = 3
    const exp = [_]u8{3};

    // mod = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF (16 bytes)
    const mod = @as([16]u8, @splat(0xFF));

    var output: [16]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);

    // Verify the result is less than the modulus
    for (output, 0..) |byte, i| {
        if (byte < mod[i]) break;
        if (byte > mod[i]) {
            try std.testing.expect(false);
        }
    }
}

test "modexp: very large exponent" {
    const allocator = std.testing.allocator;

    // base = 3
    const base = [_]u8{3};

    // exp = 0x010000000000000000 (2^64)
    const exp = [_]u8{1} ++ (@as([8]u8, @splat(0)));

    // mod = 1000000007 (large prime)
    const mod = [_]u8{ 0x3B, 0x9A, 0xCA, 0x07 };

    var output: [4]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);

    // Verify result is less than modulus
    const result = unaudited_bytesToU64(&output);
    const modulus = unaudited_bytesToU64(&mod);
    try std.testing.expect(result < modulus);
}

// Gas calculation tests

test "calculateMultiplicationComplexity: quadratic region x=1" {
    const x: usize = 1;
    const complexity = unaudited_calculateMultiplicationComplexity(x);
    // x <= 64: complexity = x^2
    try std.testing.expectEqual(@as(u64, 1), complexity);
}

test "calculateMultiplicationComplexity: quadratic region x=32" {
    const x: usize = 32;
    const complexity = unaudited_calculateMultiplicationComplexity(x);
    // x <= 64: complexity = x^2 = 1024
    try std.testing.expectEqual(@as(u64, 1024), complexity);
}

test "calculateMultiplicationComplexity: quadratic boundary x=64" {
    const x: usize = 64;
    const complexity = unaudited_calculateMultiplicationComplexity(x);
    // x == 64: complexity = x^2 = 4096
    try std.testing.expectEqual(@as(u64, 4096), complexity);
}

test "calculateMultiplicationComplexity: linear region x=65" {
    const x: usize = 65;
    const complexity = unaudited_calculateMultiplicationComplexity(x);
    // 64 < x <= 1024: complexity = x^2/4 + 96*x - 3072
    // = 4225/4 + 96*65 - 3072 = 1056.25 + 6240 - 3072 = 4224.25 = 4224 (integer)
    const expected: u64 = (65 * 65) / 4 + 96 * 65 - 3072;
    try std.testing.expectEqual(expected, complexity);
}

test "calculateMultiplicationComplexity: linear region x=512" {
    const x: usize = 512;
    const complexity = unaudited_calculateMultiplicationComplexity(x);
    // 64 < x <= 1024: complexity = x^2/4 + 96*x - 3072
    const expected: u64 = (512 * 512) / 4 + 96 * 512 - 3072;
    try std.testing.expectEqual(expected, complexity);
}

test "calculateMultiplicationComplexity: linear boundary x=1024" {
    const x: usize = 1024;
    const complexity = unaudited_calculateMultiplicationComplexity(x);
    // x == 1024: complexity = x^2/4 + 96*x - 3072
    const expected: u64 = (1024 * 1024) / 4 + 96 * 1024 - 3072;
    try std.testing.expectEqual(expected, complexity);
}

test "calculateMultiplicationComplexity: large region x=1025" {
    const x: usize = 1025;
    const complexity = unaudited_calculateMultiplicationComplexity(x);
    // x > 1024: complexity = x^2/16 + 480*x - 199680
    const expected: u64 = (1025 * 1025) / 16 + 480 * 1025 - 199680;
    try std.testing.expectEqual(expected, complexity);
}

test "calculateMultiplicationComplexity: large region x=2048" {
    const x: usize = 2048;
    const complexity = unaudited_calculateMultiplicationComplexity(x);
    // x > 1024: complexity = x^2/16 + 480*x - 199680
    const expected: u64 = (2048 * 2048) / 16 + 480 * 2048 - 199680;
    try std.testing.expectEqual(expected, complexity);
}

test "calculateMultiplicationComplexity: large region x=4096" {
    const x: usize = 4096;
    const complexity = unaudited_calculateMultiplicationComplexity(x);
    // x > 1024: complexity = x^2/16 + 480*x - 199680
    const expected: u64 = (4096 * 4096) / 16 + 480 * 4096 - 199680;
    try std.testing.expectEqual(expected, complexity);
}

test "calculateMultiplicationComplexity: verify monotonic increasing" {
    // Verify complexity increases as x increases
    var x: usize = 1;
    var prev = unaudited_calculateMultiplicationComplexity(x);
    x = 2;
    while (x <= 4096) : (x *= 2) {
        const current = unaudited_calculateMultiplicationComplexity(x);
        try std.testing.expect(current > prev);
        prev = current;
    }
}

test "calculateAdjustedExponentLength: zero length exponent" {
    const exp_len: usize = 0;
    const exp_bytes: [0]u8 = .{};
    const adj_len = unaudited_calculateAdjustedExponentLength(exp_len, &exp_bytes);
    try std.testing.expectEqual(@as(u64, 0), adj_len);
}

test "calculateAdjustedExponentLength: all zero bytes" {
    const exp_len: usize = 4;
    const exp_bytes = [_]u8{ 0, 0, 0, 0 };
    const adj_len = unaudited_calculateAdjustedExponentLength(exp_len, &exp_bytes);
    try std.testing.expectEqual(@as(u64, 0), adj_len);
}

test "calculateAdjustedExponentLength: single byte 0x01" {
    const exp_len: usize = 1;
    const exp_bytes = [_]u8{0x01};
    const adj_len = unaudited_calculateAdjustedExponentLength(exp_len, &exp_bytes);
    // First non-zero byte is 0x01, bit length = 1
    // adj_len = (1 - 0 - 1) * 8 + 1 = 0 * 8 + 1 = 1
    try std.testing.expectEqual(@as(u64, 1), adj_len);
}

test "calculateAdjustedExponentLength: single byte 0xFF" {
    const exp_len: usize = 1;
    const exp_bytes = [_]u8{0xFF};
    const adj_len = unaudited_calculateAdjustedExponentLength(exp_len, &exp_bytes);
    // First non-zero byte is 0xFF, bit length = 8
    // adj_len = (1 - 0 - 1) * 8 + 8 = 0 * 8 + 8 = 8
    try std.testing.expectEqual(@as(u64, 8), adj_len);
}

test "calculateAdjustedExponentLength: two bytes 0x01 0x00" {
    const exp_len: usize = 2;
    const exp_bytes = [_]u8{ 0x01, 0x00 };
    const adj_len = unaudited_calculateAdjustedExponentLength(exp_len, &exp_bytes);
    // First non-zero byte is 0x01 at index 0, bit length = 1
    // adj_len = (2 - 0 - 1) * 8 + 1 = 1 * 8 + 1 = 9
    try std.testing.expectEqual(@as(u64, 9), adj_len);
}

test "calculateAdjustedExponentLength: leading zeros 0x00 0x00 0x80 0x00" {
    const exp_len: usize = 4;
    const exp_bytes = [_]u8{ 0x00, 0x00, 0x80, 0x00 };
    const adj_len = unaudited_calculateAdjustedExponentLength(exp_len, &exp_bytes);
    // First non-zero byte is 0x80 at index 2, bit length = 8
    // adj_len = (4 - 2 - 1) * 8 + 8 = 1 * 8 + 8 = 16
    try std.testing.expectEqual(@as(u64, 16), adj_len);
}

test "calculateAdjustedExponentLength: leading zeros 0x00 0x00 0x01 0xFF" {
    const exp_len: usize = 4;
    const exp_bytes = [_]u8{ 0x00, 0x00, 0x01, 0xFF };
    const adj_len = unaudited_calculateAdjustedExponentLength(exp_len, &exp_bytes);
    // First non-zero byte is 0x01 at index 2, bit length = 1
    // adj_len = (4 - 2 - 1) * 8 + 1 = 1 * 8 + 1 = 9
    try std.testing.expectEqual(@as(u64, 9), adj_len);
}

test "calculateAdjustedExponentLength: maximum bit width single byte" {
    const exp_len: usize = 1;
    const exp_bytes = [_]u8{0x80};
    const adj_len = unaudited_calculateAdjustedExponentLength(exp_len, &exp_bytes);
    // First non-zero byte is 0x80, bit length = 8
    // adj_len = (1 - 0 - 1) * 8 + 8 = 0 * 8 + 8 = 8
    try std.testing.expectEqual(@as(u64, 8), adj_len);
}

test "calculateAdjustedExponentLength: maximum bit width 32 bytes" {
    const exp_len: usize = 32;
    const exp_bytes = @as([32]u8, @splat(0xFF));
    const adj_len = unaudited_calculateAdjustedExponentLength(exp_len, &exp_bytes);
    // First non-zero byte is 0xFF at index 0, bit length = 8
    // adj_len = (32 - 0 - 1) * 8 + 8 = 31 * 8 + 8 = 256
    try std.testing.expectEqual(@as(u64, 256), adj_len);
}

test "calculateAdjustedExponentLength: various bit lengths" {
    // Test byte 0x01 (1 bit)
    {
        const exp_bytes = [_]u8{0x01};
        const adj_len = unaudited_calculateAdjustedExponentLength(1, &exp_bytes);
        try std.testing.expectEqual(@as(u64, 1), adj_len);
    }
    // Test byte 0x02 (2 bits)
    {
        const exp_bytes = [_]u8{0x02};
        const adj_len = unaudited_calculateAdjustedExponentLength(1, &exp_bytes);
        try std.testing.expectEqual(@as(u64, 2), adj_len);
    }
    // Test byte 0x04 (3 bits)
    {
        const exp_bytes = [_]u8{0x04};
        const adj_len = unaudited_calculateAdjustedExponentLength(1, &exp_bytes);
        try std.testing.expectEqual(@as(u64, 3), adj_len);
    }
    // Test byte 0x08 (4 bits)
    {
        const exp_bytes = [_]u8{0x08};
        const adj_len = unaudited_calculateAdjustedExponentLength(1, &exp_bytes);
        try std.testing.expectEqual(@as(u64, 4), adj_len);
    }
    // Test byte 0x10 (5 bits)
    {
        const exp_bytes = [_]u8{0x10};
        const adj_len = unaudited_calculateAdjustedExponentLength(1, &exp_bytes);
        try std.testing.expectEqual(@as(u64, 5), adj_len);
    }
    // Test byte 0x20 (6 bits)
    {
        const exp_bytes = [_]u8{0x20};
        const adj_len = unaudited_calculateAdjustedExponentLength(1, &exp_bytes);
        try std.testing.expectEqual(@as(u64, 6), adj_len);
    }
    // Test byte 0x40 (7 bits)
    {
        const exp_bytes = [_]u8{0x40};
        const adj_len = unaudited_calculateAdjustedExponentLength(1, &exp_bytes);
        try std.testing.expectEqual(@as(u64, 7), adj_len);
    }
}

test "modexp: all zero inputs" {
    const allocator = std.testing.allocator;

    const base = [_]u8{0};
    const exp = [_]u8{0};
    const mod = [_]u8{7};
    var output: [1]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);
    // 0^0 mod 7 = 1 (by mathematical convention)
    try std.testing.expectEqual(@as(u8, 1), output[0]);
}

test "modexp: empty exponent" {
    const allocator = std.testing.allocator;

    const base = [_]u8{5};
    const exp: [0]u8 = .{};
    const mod = [_]u8{7};
    var output: [1]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);
    // base^(empty) = base^0 = 1
    try std.testing.expectEqual(@as(u8, 1), output[0]);
}

test "modexp: empty base" {
    const allocator = std.testing.allocator;

    const base: [0]u8 = .{};
    const exp = [_]u8{5};
    const mod = [_]u8{7};
    var output: [1]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);
    // (empty)^5 = 0^5 = 0
    try std.testing.expectEqual(@as(u8, 0), output[0]);
}

test "modexp: empty modulus gives division by zero" {
    const allocator = std.testing.allocator;

    const base = [_]u8{5};
    const exp = [_]u8{3};
    const mod: [0]u8 = .{};
    var output: [1]u8 = undefined;

    try std.testing.expectError(ModExpError.DivisionByZero, unauditedModexp(allocator, &base, &exp, &mod, &output));
}

test "modexp: EIP-198 test vector 1" {
    const allocator = std.testing.allocator;

    // Example from EIP-198: 2^2 mod 3 = 1
    const base = [_]u8{2};
    const exp = [_]u8{2};
    const mod = [_]u8{3};
    var output: [1]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);
    try std.testing.expectEqual(@as(u8, 1), output[0]);
}

test "modexp: EIP-198 test vector 2" {
    const allocator = std.testing.allocator;

    // Example: 5^3 mod 13 = 8
    const base = [_]u8{5};
    const exp = [_]u8{3};
    const mod = [_]u8{13};
    var output: [1]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);
    try std.testing.expectEqual(@as(u8, 8), output[0]);
}

test "modexp: boundary at GAS_QUADRATIC_THRESHOLD" {
    const allocator = std.testing.allocator;

    // Test with 64-byte values (GAS_QUADRATIC_THRESHOLD)
    const base = [_]u8{2} ++ (@as([63]u8, @splat(0)));
    const exp = [_]u8{3};
    const mod = [_]u8{0xFF} ++ (@as([63]u8, @splat(0xFF)));
    var output: [64]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);

    // Verify result is less than modulus
    var result_greater = false;
    for (output, 0..) |byte, i| {
        if (byte < mod[i]) break;
        if (byte > mod[i]) {
            result_greater = true;
            break;
        }
    }
    try std.testing.expect(!result_greater);
}

test "modexp: boundary at GAS_LINEAR_THRESHOLD" {
    const allocator = std.testing.allocator;

    // Test with 1024-byte values (GAS_LINEAR_THRESHOLD)
    var base: [1024]u8 = undefined;
    @memset(&base, 0);
    base[0] = 2;

    const exp = [_]u8{3};

    var mod: [1024]u8 = undefined;
    @memset(&mod, 0xFF);

    var output: [1024]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);

    // Verify result is less than modulus
    var result_greater = false;
    for (output, 0..) |byte, i| {
        if (byte < mod[i]) break;
        if (byte > mod[i]) {
            result_greater = true;
            break;
        }
    }
    try std.testing.expect(!result_greater);
}

test "modexp: 1^exp mod m = 1" {
    const allocator = std.testing.allocator;

    const base = [_]u8{1};
    const exp = [_]u8{100};
    const mod = [_]u8{7};
    var output: [1]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);
    try std.testing.expectEqual(@as(u8, 1), output[0]);
}

test "modexp: base^1 mod m = base mod m" {
    const allocator = std.testing.allocator;

    const base = [_]u8{10};
    const exp = [_]u8{1};
    const mod = [_]u8{7};
    var output: [1]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);
    // 10 mod 7 = 3
    try std.testing.expectEqual(@as(u8, 3), output[0]);
}

test "modexp: modulus of 1" {
    const allocator = std.testing.allocator;

    const base = [_]u8{5};
    const exp = [_]u8{3};
    const mod = [_]u8{1};
    var output: [1]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);
    // Any number mod 1 = 0
    try std.testing.expectEqual(@as(u8, 0), output[0]);
}

test "modexp: zero exponent is reduced modulo one" {
    const allocator = std.testing.allocator;

    const base = [_]u8{0};
    const exp = [_]u8{0};
    const mod = [_]u8{1};
    var output: [1]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);
    try std.testing.expectEqual(@as(u8, 0), output[0]);
}

test "modexp: result fits exactly in output buffer" {
    const allocator = std.testing.allocator;

    const base = [_]u8{2};
    const exp = [_]u8{8};
    const mod = [_]u8{ 0xFF, 0xFF };
    var output: [2]u8 = undefined;

    try unauditedModexp(allocator, &base, &exp, &mod, &output);

    // 2^8 = 256 = 0x0100
    // 256 mod 65535 = 256 = 0x0100
    try std.testing.expectEqual(@as(u8, 0x01), output[0]);
    try std.testing.expectEqual(@as(u8, 0x00), output[1]);
}

test "modexp: ModExp.modexp wrapper function" {
    const allocator = std.testing.allocator;

    const base = [_]u8{2};
    const exp = [_]u8{3};
    const mod = [_]u8{5};

    const result = try ModExp.modexp(allocator, &base, &exp, &mod);
    defer allocator.free(result);

    try std.testing.expectEqual(@as(usize, 1), result.len);
    try std.testing.expectEqual(@as(u8, 3), result[0]);
}

test "modexp: odd-width hex result is padded before output" {
    const allocator = std.testing.allocator;

    const base = [_]u8{3};
    const exp = [_]u8{3};
    const mod = [_]u8{0x0d};

    const result = try ModExp.modexp(allocator, &base, &exp, &mod);
    defer allocator.free(result);

    try std.testing.expectEqual(@as(usize, 1), result.len);
    try std.testing.expectEqual(@as(u8, 1), result[0]);
}

test "modexp: ModExp.modexp with zero modulus" {
    const allocator = std.testing.allocator;

    const base = [_]u8{2};
    const exp = [_]u8{3};
    const mod = [_]u8{0};

    const result = ModExp.modexp(allocator, &base, &exp, &mod);
    try std.testing.expectError(ModExpError.DivisionByZero, result);
}

test "modexp: gas calculation with zero exponent" {
    const base_len = 32;
    const exp_len = 1;
    const mod_len = 32;
    const exp_bytes = [_]u8{0};

    const gas = ModExp.calculateGas(base_len, exp_len, mod_len, &exp_bytes, {});
    // Should return minimum gas cost
    try std.testing.expectEqual(@as(u64, 200), gas);
}

test "modexp: gas calculation with small inputs" {
    const base_len = 1;
    const exp_len = 1;
    const mod_len = 1;
    const exp_bytes = [_]u8{1};

    const gas = ModExp.calculateGas(base_len, exp_len, mod_len, &exp_bytes, {});
    // Minimum gas cost
    try std.testing.expectEqual(@as(u64, 200), gas);
}

/// Square-and-multiply with plain integer division. Shares no code with the
/// Montgomery path.
fn referenceModexp(comptime bits: u16, base: @Int(.unsigned, bits), exponent: @Int(.unsigned, bits), modulus: @Int(.unsigned, bits)) @Int(.unsigned, bits) {
    const Wide = @Int(.unsigned, bits * 2);
    var result: Wide = 1 % @as(Wide, modulus);
    var square: Wide = base % modulus;
    var remaining = exponent;
    while (remaining != 0) : (remaining >>= 1) {
        if (remaining & 1 == 1) result = result * square % modulus;
        square = square * square % modulus;
    }
    return @intCast(result);
}

fn expectModexpMatches(comptime bits: u16, base: @Int(.unsigned, bits), exponent: @Int(.unsigned, bits), modulus: @Int(.unsigned, bits)) !void {
    const T = @Int(.unsigned, bits);
    var base_bytes: [bits / 8]u8 = undefined;
    var exponent_bytes: [bits / 8]u8 = undefined;
    var modulus_bytes: [bits / 8]u8 = undefined;
    std.mem.writeInt(T, &base_bytes, base, .big);
    std.mem.writeInt(T, &exponent_bytes, exponent, .big);
    std.mem.writeInt(T, &modulus_bytes, modulus, .big);
    var expected: [bits / 8]u8 = undefined;
    std.mem.writeInt(T, &expected, referenceModexp(bits, base, exponent, modulus), .big);
    var actual: [bits / 8]u8 = undefined;
    try unauditedModexp(std.testing.allocator, &base_bytes, &exponent_bytes, &modulus_bytes, &actual);
    try std.testing.expectEqualSlices(u8, &expected, &actual);
}

test "modexp matches plain modular arithmetic across widths and limb boundaries" {
    var prng = std.Random.DefaultPrng.init(0x5e5e);
    const rand = prng.random();
    inline for (.{ 128, 192, 256, 264, 320, 512 }) |bits| {
        const T = @Int(.unsigned, bits);
        const max = std.math.maxInt(T);
        const moduli = [_]T{ max, max - 1, max - 2, (1 << (bits - 1)) + 1, (1 << (bits - 1)) - 1, (1 << 65) + 1, (1 << 64) + 1, (1 << 64) - 1, 3 };
        for (moduli) |modulus| {
            for ([_]T{ 0, 1, 2, modulus -| 1, modulus, max }) |base| {
                for ([_]T{ 0, 1, 2, 65_537 }) |exponent| try expectModexpMatches(bits, base, exponent, modulus);
            }
            try expectModexpMatches(bits, max, max, modulus);
        }
        for (0..24) |_| {
            // Shorter moduli leave leading zero bytes in the input.
            const modulus = @max(1, rand.int(T) >> @intCast(rand.uintLessThan(u16, bits)));
            try expectModexpMatches(bits, rand.int(T), rand.int(T), modulus);
        }
    }
    // The widest modulus on the stack path, and the first one past it.
    inline for (.{ 4096, 4160 }) |bits| {
        const T = @Int(.unsigned, bits);
        try expectModexpMatches(bits, rand.int(T), 65_537, rand.int(T) | 1);
        try expectModexpMatches(bits, std.math.maxInt(T) - 1, 17, std.math.maxInt(T));
    }
}

test "modexp reduces a base that is longer than the modulus" {
    var prng = std.Random.DefaultPrng.init(0xba5e);
    const rand = prng.random();
    for (0..32) |_| {
        const base = rand.int(u1024);
        const modulus = rand.int(u256) | 1;
        var base_bytes: [128]u8 = undefined;
        var modulus_bytes: [32]u8 = undefined;
        std.mem.writeInt(u1024, &base_bytes, base, .big);
        std.mem.writeInt(u256, &modulus_bytes, modulus, .big);
        var actual: [32]u8 = undefined;
        try unauditedModexp(std.testing.allocator, &base_bytes, &.{5}, &modulus_bytes, &actual);
        const expected = referenceModexp(256, @intCast(base % modulus), 5, modulus);
        try std.testing.expectEqual(expected, std.mem.readInt(u256, &actual, .big));
    }
}
