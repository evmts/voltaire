//! AES-GCM Authenticated Encryption
//!
//! Provides AES-GCM (Galois/Counter Mode) authenticated encryption with associated data (AEAD).
//! Wraps Zig's standard library implementation with allocation-friendly interfaces.
//!
//! ## Overview
//! AES-GCM combines AES encryption in counter mode with GMAC authentication,
//! providing both confidentiality and authenticity in a single operation.
//!
//! ## Supported Variants
//! - **AES-128-GCM**: 128-bit keys, 96-bit nonces, 128-bit tags
//! - **AES-256-GCM**: 256-bit keys, 96-bit nonces, 128-bit tags
//!
//! ## Features
//! - Authenticated encryption with associated data (AEAD)
//! - Constant-time operations
//! - Hardware acceleration (AES-NI) when available
//!
//! ## CRITICAL SECURITY WARNING: Nonce Reuse
//!
//! **NEVER reuse a nonce with the same key.** Nonce reuse completely breaks
//! AES-GCM security, allowing attackers to:
//!
//! 1. **Recover XOR of plaintexts**: ct1 ⊕ ct2 = pt1 ⊕ pt2
//! 2. **Recover the authentication key (H)**: Enables forgery attacks
//! 3. **Forge arbitrary valid ciphertexts**: Complete authentication bypass
//!
//! Generate nonces using a cryptographically secure random number generator
//! (`io.randomSecure` or `aes_gcm.generateNonce(io)`). With 96-bit random nonces,
//! the birthday collision probability is negligible for up to 2^32 encryptions
//! per key (NIST limit).
//!
//! The nonce does not need to be secret - it can be stored with the ciphertext.
//! Only uniqueness matters.
//!
//! ## High-Level Usage (Recommended)
//! ```zig
//! const aes_gcm = @import("crypto").aes_gcm;
//!
//! var key = try aes_gcm.generateKey(io, .aes256);
//! defer key.deinit();
//!
//! // Auto-generates a fresh 12-byte random nonce and prepends it to ciphertext||tag
//! const sealed = try aes_gcm.encrypt(allocator, io, plaintext, &key, associated_data);
//! defer allocator.free(sealed);
//!
//! const decrypted = try aes_gcm.decrypt(allocator, sealed, &key, associated_data);
//! defer allocator.free(decrypted);
//! ```
//!
//! ## Low-Level Usage
//! ```zig
//! const aes_gcm = @import("crypto").aes_gcm;
//!
//! // Encrypt - ALWAYS use a fresh random nonce
//! const key: [16]u8 = ...;  // 128-bit key
//! const nonce = try aes_gcm.generateNonce(io);
//!
//! const ciphertext = try aes_gcm.encrypt128(
//!     allocator,
//!     plaintext,
//!     &key,
//!     &nonce,
//!     associated_data,
//! );
//! defer allocator.free(ciphertext);
//!
//! // Decrypt
//! const plaintext = try aes_gcm.decrypt128(
//!     allocator,
//!     ciphertext,
//!     &key,
//!     &nonce,
//!     associated_data,
//! );
//! defer allocator.free(plaintext);
//! ```
//!
//! ## Security Notes
//! - **NEVER reuse nonces** with the same key - this is catastrophic
//! - Uses Zig's audited std.crypto implementation
//! - Constant-time guarantee from underlying primitives
//! - Authentication tag prevents tampering
//! - Rotate keys after 2^32 encryptions (NIST recommendation)
//!
//! ## References
//! - [NIST SP 800-38D](https://csrc.nist.gov/publications/detail/sp/800-38d/final) - GCM specification

const std = @import("std");
const crypto = std.crypto;
const constant_time = @import("constant_time.zig");
const pbkdf2 = crypto.pwhash.pbkdf2;
const HmacSha256 = crypto.auth.hmac.sha2.HmacSha256;

/// AES-GCM (Galois/Counter Mode) authenticated encryption
/// Re-exports Zig's standard library AES-GCM implementation
pub const Aes128Gcm = crypto.aead.aes_gcm.Aes128Gcm;
pub const Aes256Gcm = crypto.aead.aes_gcm.Aes256Gcm;

/// Key sizes
pub const AES128_KEY_SIZE = 16;
pub const AES256_KEY_SIZE = 32;
pub const NONCE_SIZE = 12;
pub const TAG_SIZE = 16;

/// Error set for AES-GCM operations.
pub const AesGcmError = error{
    InvalidKeyLength,
    InvalidNonceLength,
    InvalidCiphertextLength,
    AuthenticationFailed,
    EntropyUnavailable,
    InvalidIterations,
    WeakParameters,
    OutputTooLong,
    OutOfMemory,
};

/// Supported AES-GCM key sizes in bits.
pub const KeyBits = enum(u16) {
    aes128 = 128,
    aes256 = 256,

    /// Return key size in bytes (16 or 32).
    pub fn byteLen(self: KeyBits) usize {
        return switch (self) {
            .aes128 => AES128_KEY_SIZE,
            .aes256 => AES256_KEY_SIZE,
        };
    }
};

/// High-level AES-GCM key supporting 128-bit and 256-bit keys.
/// Call `deinit()` when finished to scrub key bytes from memory.
pub const Key = union(KeyBits) {
    aes128: [AES128_KEY_SIZE]u8,
    aes256: [AES256_KEY_SIZE]u8,

    /// Borrow the raw key bytes without allocating.
    pub fn asBytes(self: *const Key) []const u8 {
        return switch (self.*) {
            .aes128 => |*k| k[0..],
            .aes256 => |*k| k[0..],
        };
    }

    /// Return the key size variant (`.aes128` or `.aes256`).
    pub fn bits(self: Key) KeyBits {
        return std.meta.activeTag(self);
    }

    /// Scrub key material in memory using volatile writes.
    pub fn deinit(self: *Key) void {
        switch (self.*) {
            .aes128 => |*k| constant_time.secureZero(AES128_KEY_SIZE, k),
            .aes256 => |*k| constant_time.secureZero(AES256_KEY_SIZE, k),
        }
    }
};

/// Generate a cryptographically secure random AES-GCM key (128 or 256 bits).
pub fn generateKey(io: std.Io, key_bits: KeyBits) AesGcmError!Key {
    return switch (key_bits) {
        .aes128 => blk: {
            var bytes: [AES128_KEY_SIZE]u8 = undefined;
            io.randomSecure(&bytes) catch return error.EntropyUnavailable;
            break :blk .{ .aes128 = bytes };
        },
        .aes256 => blk: {
            var bytes: [AES256_KEY_SIZE]u8 = undefined;
            io.randomSecure(&bytes) catch return error.EntropyUnavailable;
            break :blk .{ .aes256 = bytes };
        },
    };
}

/// Import a raw 16-byte (AES-128) or 32-byte (AES-256) key.
pub fn importKey(raw: []const u8) AesGcmError!Key {
    return switch (raw.len) {
        AES128_KEY_SIZE => .{ .aes128 = raw[0..AES128_KEY_SIZE].* },
        AES256_KEY_SIZE => .{ .aes256 = raw[0..AES256_KEY_SIZE].* },
        else => error.InvalidKeyLength,
    };
}

/// Export key bytes into a newly allocated slice (caller owns and should scrub/free).
pub fn exportKey(allocator: std.mem.Allocator, key: *const Key) std.mem.Allocator.Error![]u8 {
    return allocator.dupe(u8, key.asBytes());
}

/// Generate a cryptographically secure random 12-byte (96-bit) nonce.
pub fn generateNonce(io: std.Io) AesGcmError![NONCE_SIZE]u8 {
    var nonce: [NONCE_SIZE]u8 = undefined;
    io.randomSecure(&nonce) catch return error.EntropyUnavailable;
    return nonce;
}

/// Derive an AES-128 or AES-256 key from a password and salt using PBKDF2-HMAC-SHA256.
pub fn deriveKey(
    password: []const u8,
    salt: []const u8,
    iterations: u32,
    key_bits: KeyBits,
) AesGcmError!Key {
    if (iterations == 0) return error.InvalidIterations;
    return switch (key_bits) {
        .aes128 => blk: {
            var out: [AES128_KEY_SIZE]u8 = undefined;
            pbkdf2(&out, password, salt, iterations, HmacSha256) catch |err| {
                return switch (err) {
                    error.WeakParameters => error.WeakParameters,
                    error.OutputTooLong => error.OutputTooLong,
                };
            };
            break :blk .{ .aes128 = out };
        },
        .aes256 => blk: {
            var out: [AES256_KEY_SIZE]u8 = undefined;
            pbkdf2(&out, password, salt, iterations, HmacSha256) catch |err| {
                return switch (err) {
                    error.WeakParameters => error.WeakParameters,
                    error.OutputTooLong => error.OutputTooLong,
                };
            };
            break :blk .{ .aes256 = out };
        },
    };
}

/// Encrypt data with an explicit nonce using a high-level `Key`.
/// Returns `ciphertext || tag` (length `plaintext.len + TAG_SIZE`).
pub fn encryptWithNonce(
    allocator: std.mem.Allocator,
    plaintext: []const u8,
    key: *const Key,
    nonce: []const u8,
    additional_data: []const u8,
) AesGcmError![]u8 {
    return switch (key.*) {
        .aes128 => |*k| encrypt128(allocator, plaintext, k, nonce, additional_data),
        .aes256 => |*k| encrypt256(allocator, plaintext, k, nonce, additional_data),
    };
}

/// Decrypt `ciphertext || tag` with an explicit nonce using a high-level `Key`.
pub fn decryptWithNonce(
    allocator: std.mem.Allocator,
    ciphertext_with_tag: []const u8,
    key: *const Key,
    nonce: []const u8,
    additional_data: []const u8,
) AesGcmError![]u8 {
    return switch (key.*) {
        .aes128 => |*k| decrypt128(allocator, ciphertext_with_tag, k, nonce, additional_data),
        .aes256 => |*k| decrypt256(allocator, ciphertext_with_tag, k, nonce, additional_data),
    };
}

/// High-level authenticated encryption with automatic fresh 12-byte random nonce.
/// Returns `nonce (12 B) || ciphertext || tag (16 B)` (caller owns returned slice).
pub fn encrypt(
    allocator: std.mem.Allocator,
    io: std.Io,
    plaintext: []const u8,
    key: *const Key,
    additional_data: []const u8,
) AesGcmError![]u8 {
    const nonce = try generateNonce(io);
    const total_len = NONCE_SIZE + plaintext.len + TAG_SIZE;
    const result = try allocator.alloc(u8, total_len);
    errdefer allocator.free(result);

    @memcpy(result[0..NONCE_SIZE], &nonce);
    const ciphertext = result[NONCE_SIZE .. NONCE_SIZE + plaintext.len];
    var tag: [TAG_SIZE]u8 = undefined;

    switch (key.*) {
        .aes128 => |k| Aes128Gcm.encrypt(ciphertext, &tag, plaintext, additional_data, nonce, k),
        .aes256 => |k| Aes256Gcm.encrypt(ciphertext, &tag, plaintext, additional_data, nonce, k),
    }

    @memcpy(result[NONCE_SIZE + plaintext.len ..], &tag);
    return result;
}

/// High-level authenticated decryption of a payload produced by `encrypt`.
/// Expects `nonce (12 B) || ciphertext || tag (16 B)` (caller owns returned plaintext).
pub fn decrypt(
    allocator: std.mem.Allocator,
    sealed: []const u8,
    key: *const Key,
    additional_data: []const u8,
) AesGcmError![]u8 {
    if (sealed.len < NONCE_SIZE + TAG_SIZE) return error.InvalidCiphertextLength;
    const nonce = sealed[0..NONCE_SIZE];
    const ciphertext_with_tag = sealed[NONCE_SIZE..];
    return decryptWithNonce(allocator, ciphertext_with_tag, key, nonce, additional_data);
}

/// Encrypt data with AES-128-GCM
pub fn encrypt128(
    allocator: std.mem.Allocator,
    plaintext: []const u8,
    key: []const u8,
    nonce: []const u8,
    additional_data: []const u8,
) ![]u8 {
    if (key.len != AES128_KEY_SIZE) return error.InvalidKeyLength;
    if (nonce.len != NONCE_SIZE) return error.InvalidNonceLength;

    const ciphertext_len = plaintext.len + TAG_SIZE;
    const result = try allocator.alloc(u8, ciphertext_len);

    const ciphertext = result[0..plaintext.len];
    var tag: [TAG_SIZE]u8 = undefined;

    Aes128Gcm.encrypt(ciphertext, &tag, plaintext, additional_data, nonce[0..NONCE_SIZE].*, key[0..AES128_KEY_SIZE].*);

    @memcpy(result[plaintext.len..], &tag);

    return result;
}

/// Decrypt data with AES-128-GCM
pub fn decrypt128(
    allocator: std.mem.Allocator,
    ciphertext_with_tag: []const u8,
    key: []const u8,
    nonce: []const u8,
    additional_data: []const u8,
) ![]u8 {
    if (key.len != AES128_KEY_SIZE) return error.InvalidKeyLength;
    if (nonce.len != NONCE_SIZE) return error.InvalidNonceLength;
    if (ciphertext_with_tag.len < TAG_SIZE) return error.InvalidCiphertextLength;

    const ciphertext_len = ciphertext_with_tag.len - TAG_SIZE;
    const ciphertext = ciphertext_with_tag[0..ciphertext_len];
    const tag = ciphertext_with_tag[ciphertext_len..][0..TAG_SIZE];

    const result = try allocator.alloc(u8, ciphertext_len);

    Aes128Gcm.decrypt(result, ciphertext, tag.*, additional_data, nonce[0..NONCE_SIZE].*, key[0..AES128_KEY_SIZE].*) catch {
        allocator.free(result);
        return error.AuthenticationFailed;
    };

    return result;
}

/// Encrypt data with AES-256-GCM
pub fn encrypt256(
    allocator: std.mem.Allocator,
    plaintext: []const u8,
    key: []const u8,
    nonce: []const u8,
    additional_data: []const u8,
) ![]u8 {
    if (key.len != AES256_KEY_SIZE) return error.InvalidKeyLength;
    if (nonce.len != NONCE_SIZE) return error.InvalidNonceLength;

    const ciphertext_len = plaintext.len + TAG_SIZE;
    const result = try allocator.alloc(u8, ciphertext_len);

    const ciphertext = result[0..plaintext.len];
    var tag: [TAG_SIZE]u8 = undefined;

    Aes256Gcm.encrypt(ciphertext, &tag, plaintext, additional_data, nonce[0..NONCE_SIZE].*, key[0..AES256_KEY_SIZE].*);

    @memcpy(result[plaintext.len..], &tag);

    return result;
}

/// Decrypt data with AES-256-GCM
pub fn decrypt256(
    allocator: std.mem.Allocator,
    ciphertext_with_tag: []const u8,
    key: []const u8,
    nonce: []const u8,
    additional_data: []const u8,
) ![]u8 {
    if (key.len != AES256_KEY_SIZE) return error.InvalidKeyLength;
    if (nonce.len != NONCE_SIZE) return error.InvalidNonceLength;
    if (ciphertext_with_tag.len < TAG_SIZE) return error.InvalidCiphertextLength;

    const ciphertext_len = ciphertext_with_tag.len - TAG_SIZE;
    const ciphertext = ciphertext_with_tag[0..ciphertext_len];
    const tag = ciphertext_with_tag[ciphertext_len..][0..TAG_SIZE];

    const result = try allocator.alloc(u8, ciphertext_len);

    Aes256Gcm.decrypt(result, ciphertext, tag.*, additional_data, nonce[0..NONCE_SIZE].*, key[0..AES256_KEY_SIZE].*) catch {
        allocator.free(result);
        return error.AuthenticationFailed;
    };

    return result;
}

test "aes128-gcm basic" {
    const allocator = std.testing.allocator;

    const key = @as([AES128_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const plaintext = "Hello, AES-GCM!";
    const additional_data = "metadata";

    // Encrypt
    const ciphertext = try encrypt128(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    try std.testing.expect(ciphertext.len == plaintext.len + TAG_SIZE);

    // Decrypt
    const decrypted = try decrypt128(allocator, ciphertext, &key, &nonce, additional_data);
    defer allocator.free(decrypted);

    try std.testing.expectEqualSlices(u8, plaintext, decrypted);
}

test "aes256-gcm basic" {
    const allocator = std.testing.allocator;

    const key = @as([AES256_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const plaintext = "Hello, AES-256-GCM!";
    const additional_data = "";

    // Encrypt
    const ciphertext = try encrypt256(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    try std.testing.expect(ciphertext.len == plaintext.len + TAG_SIZE);

    // Decrypt
    const decrypted = try decrypt256(allocator, ciphertext, &key, &nonce, additional_data);
    defer allocator.free(decrypted);

    try std.testing.expectEqualSlices(u8, plaintext, decrypted);
}

test "aes-gcm wrong key fails" {
    const allocator = std.testing.allocator;

    const key = @as([AES128_KEY_SIZE]u8, @splat(1));
    const wrong_key = @as([AES128_KEY_SIZE]u8, @splat(2));
    const nonce = @as([NONCE_SIZE]u8, @splat(3));
    const plaintext = "test";
    const additional_data = "";

    const ciphertext = try encrypt128(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    const result = decrypt128(allocator, ciphertext, &wrong_key, &nonce, additional_data);
    try std.testing.expectError(error.AuthenticationFailed, result);
}

test "aes128-gcm empty plaintext" {
    const allocator = std.testing.allocator;

    const key = @as([AES128_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const plaintext = "";
    const additional_data = "";

    const ciphertext = try encrypt128(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    try std.testing.expect(ciphertext.len == TAG_SIZE);

    const decrypted = try decrypt128(allocator, ciphertext, &key, &nonce, additional_data);
    defer allocator.free(decrypted);

    try std.testing.expectEqualSlices(u8, plaintext, decrypted);
}

test "aes256-gcm empty plaintext" {
    const allocator = std.testing.allocator;

    const key = @as([AES256_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const plaintext = "";
    const additional_data = "";

    const ciphertext = try encrypt256(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    try std.testing.expect(ciphertext.len == TAG_SIZE);

    const decrypted = try decrypt256(allocator, ciphertext, &key, &nonce, additional_data);
    defer allocator.free(decrypted);

    try std.testing.expectEqualSlices(u8, plaintext, decrypted);
}

test "aes128-gcm wrong nonce fails" {
    const allocator = std.testing.allocator;

    const key = @as([AES128_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const wrong_nonce = @as([NONCE_SIZE]u8, @splat(3));
    const plaintext = "test";
    const additional_data = "";

    const ciphertext = try encrypt128(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    const result = decrypt128(allocator, ciphertext, &key, &wrong_nonce, additional_data);
    try std.testing.expectError(error.AuthenticationFailed, result);
}

test "aes256-gcm wrong nonce fails" {
    const allocator = std.testing.allocator;

    const key = @as([AES256_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const wrong_nonce = @as([NONCE_SIZE]u8, @splat(3));
    const plaintext = "test";
    const additional_data = "";

    const ciphertext = try encrypt256(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    const result = decrypt256(allocator, ciphertext, &key, &wrong_nonce, additional_data);
    try std.testing.expectError(error.AuthenticationFailed, result);
}

test "aes128-gcm modified ciphertext fails" {
    const allocator = std.testing.allocator;

    const key = @as([AES128_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const plaintext = "test message";
    const additional_data = "";

    const ciphertext = try encrypt128(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    var modified = try allocator.alloc(u8, ciphertext.len);
    defer allocator.free(modified);
    @memcpy(modified, ciphertext);
    modified[0] ^= 1;

    const result = decrypt128(allocator, modified, &key, &nonce, additional_data);
    try std.testing.expectError(error.AuthenticationFailed, result);
}

test "aes256-gcm modified tag fails" {
    const allocator = std.testing.allocator;

    const key = @as([AES256_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const plaintext = "test message";
    const additional_data = "";

    const ciphertext = try encrypt256(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    var modified = try allocator.alloc(u8, ciphertext.len);
    defer allocator.free(modified);
    @memcpy(modified, ciphertext);
    modified[ciphertext.len - 1] ^= 1;

    const result = decrypt256(allocator, modified, &key, &nonce, additional_data);
    try std.testing.expectError(error.AuthenticationFailed, result);
}

test "aes128-gcm wrong aad fails" {
    const allocator = std.testing.allocator;

    const key = @as([AES128_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const plaintext = "test";
    const aad1 = "metadata1";
    const aad2 = "metadata2";

    const ciphertext = try encrypt128(allocator, plaintext, &key, &nonce, aad1);
    defer allocator.free(ciphertext);

    const result = decrypt128(allocator, ciphertext, &key, &nonce, aad2);
    try std.testing.expectError(error.AuthenticationFailed, result);
}

test "aes256-gcm large plaintext" {
    const allocator = std.testing.allocator;

    const key = @as([AES256_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const additional_data = "";

    const plaintext = try allocator.alloc(u8, 10000);
    defer allocator.free(plaintext);
    @memset(plaintext, 0xAB);

    const ciphertext = try encrypt256(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    try std.testing.expect(ciphertext.len == plaintext.len + TAG_SIZE);

    const decrypted = try decrypt256(allocator, ciphertext, &key, &nonce, additional_data);
    defer allocator.free(decrypted);

    try std.testing.expectEqualSlices(u8, plaintext, decrypted);
}

test "aes128-gcm invalid key length" {
    const allocator = std.testing.allocator;

    const wrong_key = @as([15]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const plaintext = "test";
    const additional_data = "";

    const result = encrypt128(allocator, plaintext, &wrong_key, &nonce, additional_data);
    try std.testing.expectError(error.InvalidKeyLength, result);
}

test "aes256-gcm invalid key length" {
    const allocator = std.testing.allocator;

    const wrong_key = @as([31]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const plaintext = "test";
    const additional_data = "";

    const result = encrypt256(allocator, plaintext, &wrong_key, &nonce, additional_data);
    try std.testing.expectError(error.InvalidKeyLength, result);
}

test "aes128-gcm invalid nonce length" {
    const allocator = std.testing.allocator;

    const key = @as([AES128_KEY_SIZE]u8, @splat(1));
    const wrong_nonce = @as([11]u8, @splat(2));
    const plaintext = "test";
    const additional_data = "";

    const result = encrypt128(allocator, plaintext, &key, &wrong_nonce, additional_data);
    try std.testing.expectError(error.InvalidNonceLength, result);
}

test "aes256-gcm invalid nonce length" {
    const allocator = std.testing.allocator;

    const key = @as([AES256_KEY_SIZE]u8, @splat(1));
    const wrong_nonce = @as([13]u8, @splat(2));
    const plaintext = "test";
    const additional_data = "";

    const result = encrypt256(allocator, plaintext, &key, &wrong_nonce, additional_data);
    try std.testing.expectError(error.InvalidNonceLength, result);
}

test "aes128-gcm ciphertext too short" {
    const allocator = std.testing.allocator;

    const key = @as([AES128_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const too_short = @as([15]u8, @splat(0));
    const additional_data = "";

    const result = decrypt128(allocator, &too_short, &key, &nonce, additional_data);
    try std.testing.expectError(error.InvalidCiphertextLength, result);
}

test "aes256-gcm ciphertext too short" {
    const allocator = std.testing.allocator;

    const key = @as([AES256_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const too_short = @as([10]u8, @splat(0));
    const additional_data = "";

    const result = decrypt256(allocator, &too_short, &key, &nonce, additional_data);
    try std.testing.expectError(error.InvalidCiphertextLength, result);
}

test "aes128-gcm all-zero key" {
    const allocator = std.testing.allocator;

    const key = @as([AES128_KEY_SIZE]u8, @splat(0));
    const nonce = @as([NONCE_SIZE]u8, @splat(0));
    const plaintext = "test";
    const additional_data = "";

    const ciphertext = try encrypt128(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    const decrypted = try decrypt128(allocator, ciphertext, &key, &nonce, additional_data);
    defer allocator.free(decrypted);

    try std.testing.expectEqualSlices(u8, plaintext, decrypted);
}

test "aes256-gcm all-ones key" {
    const allocator = std.testing.allocator;

    const key = @as([AES256_KEY_SIZE]u8, @splat(0xFF));
    const nonce = @as([NONCE_SIZE]u8, @splat(0xFF));
    const plaintext = "test";
    const additional_data = "";

    const ciphertext = try encrypt256(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    const decrypted = try decrypt256(allocator, ciphertext, &key, &nonce, additional_data);
    defer allocator.free(decrypted);

    try std.testing.expectEqualSlices(u8, plaintext, decrypted);
}

test "aes128-gcm deterministic encryption" {
    const allocator = std.testing.allocator;

    const key = @as([AES128_KEY_SIZE]u8, @splat(1));
    const nonce = @as([NONCE_SIZE]u8, @splat(2));
    const plaintext = "test";
    const additional_data = "";

    const ciphertext1 = try encrypt128(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext1);

    const ciphertext2 = try encrypt128(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext2);

    try std.testing.expectEqualSlices(u8, ciphertext1, ciphertext2);
}

test "aes256-gcm different nonces produce different ciphertext" {
    const allocator = std.testing.allocator;

    const key = @as([AES256_KEY_SIZE]u8, @splat(1));
    const nonce1 = @as([NONCE_SIZE]u8, @splat(2));
    const nonce2 = @as([NONCE_SIZE]u8, @splat(3));
    const plaintext = "test";
    const additional_data = "";

    const ciphertext1 = try encrypt256(allocator, plaintext, &key, &nonce1, additional_data);
    defer allocator.free(ciphertext1);

    const ciphertext2 = try encrypt256(allocator, plaintext, &key, &nonce2, additional_data);
    defer allocator.free(ciphertext2);

    const equal = std.mem.eql(u8, ciphertext1, ciphertext2);
    try std.testing.expect(!equal);
}

// SECURITY DOCUMENTATION TEST: Nonce reuse vulnerability
//
// This test documents the CATASTROPHIC security failure that occurs
// when nonces are reused with the same key in AES-GCM.
//
// When nonces are reused, an attacker can:
// 1. XOR ciphertexts to get XOR of plaintexts: ct1 ⊕ ct2 = pt1 ⊕ pt2
// 2. Recover the authentication key H
// 3. Forge arbitrary valid ciphertexts
//
// NEVER reuse nonces. Always generate fresh random nonces for each encryption.
test "SECURITY: nonce reuse allows XOR of plaintexts to be recovered" {
    const allocator = std.testing.allocator;

    const key = @as([AES128_KEY_SIZE]u8, @splat(1));
    const reused_nonce = @as([NONCE_SIZE]u8, @splat(42)); // BAD: reused nonce

    const plaintext1 = "Secret message A";
    const plaintext2 = "Secret message B";
    const additional_data = "";

    const ciphertext1 = try encrypt128(allocator, plaintext1, &key, &reused_nonce, additional_data);
    defer allocator.free(ciphertext1);

    const ciphertext2 = try encrypt128(allocator, plaintext2, &key, &reused_nonce, additional_data);
    defer allocator.free(ciphertext2);

    // XOR the ciphertext bodies (excluding the 16-byte auth tag)
    const ct1_body = ciphertext1[0 .. ciphertext1.len - TAG_SIZE];
    const ct2_body = ciphertext2[0 .. ciphertext2.len - TAG_SIZE];

    var xor_result: [plaintext1.len]u8 = undefined;
    for (0..plaintext1.len) |i| {
        xor_result[i] = ct1_body[i] ^ ct2_body[i];
    }

    // XOR of plaintexts
    var pt_xor: [plaintext1.len]u8 = undefined;
    for (0..plaintext1.len) |i| {
        pt_xor[i] = plaintext1[i] ^ plaintext2[i];
    }

    // With nonce reuse, XOR of ciphertexts equals XOR of plaintexts
    // This is a COMPLETE SECURITY FAILURE - attackers can recover plaintext
    try std.testing.expectEqualSlices(u8, &pt_xor, &xor_result);
}

test "aes128-gcm NIST vector: all zeros" {
    const allocator = std.testing.allocator;

    const key = @as([AES128_KEY_SIZE]u8, @splat(0));
    const nonce = @as([NONCE_SIZE]u8, @splat(0));
    const plaintext = "";
    const additional_data = "";

    const ciphertext = try encrypt128(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    const expected_tag = [_]u8{ 0x58, 0xe2, 0xfc, 0xce, 0xfa, 0x7e, 0x30, 0x61, 0x36, 0x7f, 0x1d, 0x57, 0xa4, 0xe7, 0x45, 0x5a };
    try std.testing.expectEqualSlices(u8, &expected_tag, ciphertext);
}

test "aes256-gcm NIST vector: all zeros" {
    const allocator = std.testing.allocator;

    const key = @as([AES256_KEY_SIZE]u8, @splat(0));
    const nonce = @as([NONCE_SIZE]u8, @splat(0));
    const plaintext = "";
    const additional_data = "";

    const ciphertext = try encrypt256(allocator, plaintext, &key, &nonce, additional_data);
    defer allocator.free(ciphertext);

    const expected_tag = [_]u8{ 0x53, 0x0f, 0x8a, 0xfb, 0xc7, 0x45, 0x36, 0xb9, 0xa9, 0x63, 0xb4, 0xf1, 0xc4, 0xcb, 0x73, 0x8b };
    try std.testing.expectEqualSlices(u8, &expected_tag, ciphertext);
}

test "high-level generateKey, exportKey, importKey, and deinit zeroize" {
    const allocator = std.testing.allocator;

    inline for (.{ KeyBits.aes128, KeyBits.aes256 }) |key_bits| {
        var key1 = try generateKey(std.testing.io, key_bits);
        defer key1.deinit();
        var key2 = try generateKey(std.testing.io, key_bits);
        defer key2.deinit();

        try std.testing.expectEqual(key_bits, key1.bits());
        try std.testing.expectEqual(key_bits.byteLen(), key1.asBytes().len);
        try std.testing.expect(!std.mem.eql(u8, key1.asBytes(), key2.asBytes()));

        const exported = try exportKey(allocator, &key1);
        defer {
            constant_time.secureZeroSlice(exported);
            allocator.free(exported);
        }
        try std.testing.expectEqualSlices(u8, key1.asBytes(), exported);

        var imported = try importKey(exported);
        defer imported.deinit();
        try std.testing.expectEqual(key_bits, imported.bits());
        try std.testing.expectEqualSlices(u8, key1.asBytes(), imported.asBytes());

        // Verify deinit scrubs key bytes in-place
        imported.deinit();
        const zeros = @as([AES256_KEY_SIZE]u8, @splat(0));
        try std.testing.expectEqualSlices(u8, zeros[0..key_bits.byteLen()], imported.asBytes());
    }
}

test "high-level importKey rejects invalid lengths" {
    const bad_lengths = [_]usize{ 0, 1, 15, 17, 24, 31, 33, 64 };
    const buf = @as([64]u8, @splat(0xab));
    for (bad_lengths) |len| {
        try std.testing.expectError(error.InvalidKeyLength, importKey(buf[0..len]));
    }
}

test "high-level generateNonce produces unique 12-byte nonces" {
    const n1 = try generateNonce(std.testing.io);
    const n2 = try generateNonce(std.testing.io);
    try std.testing.expectEqual(@as(usize, NONCE_SIZE), n1.len);
    try std.testing.expect(!std.mem.eql(u8, &n1, &n2));
}

test "high-level encrypt and decrypt auto-nonce roundtrip (AES-128 & AES-256)" {
    const allocator = std.testing.allocator;

    inline for (.{ KeyBits.aes128, KeyBits.aes256 }) |key_bits| {
        var key = try generateKey(std.testing.io, key_bits);
        defer key.deinit();

        const cases = [_]struct { pt: []const u8, aad: []const u8 }{
            .{ .pt = "", .aad = "" },
            .{ .pt = "", .aad = "header-only" },
            .{ .pt = "Hello, high-level AES-GCM!", .aad = "" },
            .{ .pt = "Authenticated payload", .aad = "chain=1;version=2" },
        };

        for (cases) |c| {
            const sealed = try encrypt(allocator, std.testing.io, c.pt, &key, c.aad);
            defer allocator.free(sealed);

            try std.testing.expectEqual(NONCE_SIZE + c.pt.len + TAG_SIZE, sealed.len);

            const decrypted = try decrypt(allocator, sealed, &key, c.aad);
            defer allocator.free(decrypted);
            try std.testing.expectEqualSlices(u8, c.pt, decrypted);

            // Wire compatibility with explicit-nonce low-level API
            const via_explicit = try decryptWithNonce(
                allocator,
                sealed[NONCE_SIZE..],
                &key,
                sealed[0..NONCE_SIZE],
                c.aad,
            );
            defer allocator.free(via_explicit);
            try std.testing.expectEqualSlices(u8, c.pt, via_explicit);
        }
    }
}

test "high-level encrypt uses fresh random nonce per call" {
    const allocator = std.testing.allocator;
    var key = try generateKey(std.testing.io, .aes256);
    defer key.deinit();

    const plaintext = "identical message";
    const s1 = try encrypt(allocator, std.testing.io, plaintext, &key, "");
    defer allocator.free(s1);
    const s2 = try encrypt(allocator, std.testing.io, plaintext, &key, "");
    defer allocator.free(s2);

    try std.testing.expect(!std.mem.eql(u8, s1[0..NONCE_SIZE], s2[0..NONCE_SIZE]));
    try std.testing.expect(!std.mem.eql(u8, s1, s2));

    const p1 = try decrypt(allocator, s1, &key, "");
    defer allocator.free(p1);
    const p2 = try decrypt(allocator, s2, &key, "");
    defer allocator.free(p2);
    try std.testing.expectEqualSlices(u8, plaintext, p1);
    try std.testing.expectEqualSlices(u8, plaintext, p2);
}

test "high-level decrypt rejects tampering, wrong key, wrong AAD, and truncated payloads" {
    const allocator = std.testing.allocator;
    var key = try generateKey(std.testing.io, .aes256);
    defer key.deinit();
    var wrong_key = try generateKey(std.testing.io, .aes256);
    defer wrong_key.deinit();
    var key128 = try generateKey(std.testing.io, .aes128);
    defer key128.deinit();

    const plaintext = "tamper sensitive";
    const aad = "context-aad";
    const sealed = try encrypt(allocator, std.testing.io, plaintext, &key, aad);
    defer allocator.free(sealed);

    // Flip nonce, ciphertext, and tag bytes
    for ([_]usize{ 0, NONCE_SIZE - 1, NONCE_SIZE, sealed.len - TAG_SIZE, sealed.len - 1 }) |idx| {
        const tampered = try allocator.dupe(u8, sealed);
        defer allocator.free(tampered);
        tampered[idx] ^= 0x01;
        try std.testing.expectError(error.AuthenticationFailed, decrypt(allocator, tampered, &key, aad));
    }

    // Wrong key, wrong key size, wrong AAD
    try std.testing.expectError(error.AuthenticationFailed, decrypt(allocator, sealed, &wrong_key, aad));
    try std.testing.expectError(error.AuthenticationFailed, decrypt(allocator, sealed, &key128, aad));
    try std.testing.expectError(error.AuthenticationFailed, decrypt(allocator, sealed, &key, "wrong-aad"));

    // Truncated sealed payloads (< NONCE_SIZE + TAG_SIZE = 28 bytes)
    for ([_]usize{ 0, 1, 11, 12, 27 }) |len| {
        try std.testing.expectError(error.InvalidCiphertextLength, decrypt(allocator, sealed[0..len], &key, aad));
    }
}

test "high-level encryptWithNonce matches low-level encrypt128 and encrypt256" {
    const allocator = std.testing.allocator;
    const nonce = @as([NONCE_SIZE]u8, @splat(0x42));
    const pt = "parity check";
    const aad = "aad";

    const raw128 = @as([AES128_KEY_SIZE]u8, @splat(0x11));
    var k128 = try importKey(&raw128);
    defer k128.deinit();
    const ct128_hi = try encryptWithNonce(allocator, pt, &k128, &nonce, aad);
    defer allocator.free(ct128_hi);
    const ct128_lo = try encrypt128(allocator, pt, &raw128, &nonce, aad);
    defer allocator.free(ct128_lo);
    try std.testing.expectEqualSlices(u8, ct128_lo, ct128_hi);

    const raw256 = @as([AES256_KEY_SIZE]u8, @splat(0x22));
    var k256 = try importKey(&raw256);
    defer k256.deinit();
    const ct256_hi = try encryptWithNonce(allocator, pt, &k256, &nonce, aad);
    defer allocator.free(ct256_hi);
    const ct256_lo = try encrypt256(allocator, pt, &raw256, &nonce, aad);
    defer allocator.free(ct256_lo);
    try std.testing.expectEqualSlices(u8, ct256_lo, ct256_hi);
}

test "high-level deriveKey PBKDF2-HMAC-SHA256 matches standard vectors" {
    // Vectors verified against Python hashlib.pbkdf2_hmac('sha256', b'password', b'salt', c, dklen)
    const expected_1_256 = [_]u8{
        0x12, 0x0f, 0xb6, 0xcf, 0xfc, 0xf8, 0xb3, 0x2c, 0x43, 0xe7, 0x22, 0x52, 0x56, 0xc4, 0xf8, 0x37,
        0xa8, 0x65, 0x48, 0xc9, 0x2c, 0xcc, 0x35, 0x48, 0x08, 0x05, 0x98, 0x7c, 0xb7, 0x0b, 0xe1, 0x7b,
    };
    const expected_2_128 = [_]u8{
        0xae, 0x4d, 0x0c, 0x95, 0xaf, 0x6b, 0x46, 0xd3, 0x2d, 0x0a, 0xdf, 0xf9, 0x28, 0xf0, 0x6d, 0xd0,
    };
    const expected_4096_256 = [_]u8{
        0xc5, 0xe4, 0x78, 0xd5, 0x92, 0x88, 0xc8, 0x41, 0xaa, 0x53, 0x0d, 0xb6, 0x84, 0x5c, 0x4c, 0x8d,
        0x96, 0x28, 0x93, 0xa0, 0x01, 0xce, 0x4e, 0x11, 0xa4, 0x96, 0x38, 0x73, 0xaa, 0x98, 0x13, 0x4a,
    };

    var dk1 = try deriveKey("password", "salt", 1, .aes256);
    defer dk1.deinit();
    try std.testing.expectEqualSlices(u8, &expected_1_256, dk1.asBytes());

    var dk2 = try deriveKey("password", "salt", 2, .aes128);
    defer dk2.deinit();
    try std.testing.expectEqualSlices(u8, &expected_2_128, dk2.asBytes());

    var dk4096 = try deriveKey("password", "salt", 4096, .aes256);
    defer dk4096.deinit();
    try std.testing.expectEqualSlices(u8, &expected_4096_256, dk4096.asBytes());

    // Zero iterations rejected
    try std.testing.expectError(error.InvalidIterations, deriveKey("password", "salt", 0, .aes256));

    // End-to-end password-derived encryption roundtrip
    const allocator = std.testing.allocator;
    const secret = "wallet seed backup";
    const sealed = try encrypt(allocator, std.testing.io, secret, &dk4096, "keystore-v1");
    defer allocator.free(sealed);
    const recovered = try decrypt(allocator, sealed, &dk4096, "keystore-v1");
    defer allocator.free(recovered);
    try std.testing.expectEqualSlices(u8, secret, recovered);
}
