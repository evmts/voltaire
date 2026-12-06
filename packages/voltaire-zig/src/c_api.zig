const std = @import("std");
const primitives = @import("primitives");
const crypto = @import("crypto");
const builtin = @import("builtin");

// Import state-manager and blockchain modules to include their exports
// Note: These are only available for native builds, not WASM (they require FFI features not supported in WASM)
const state_manager_c_api = if (builtin.target.cpu.arch == .wasm32 or builtin.target.cpu.arch == .wasm64) void else @import("state-manager/c_api.zig");
const blockchain_c_api = if (builtin.target.cpu.arch == .wasm32 or builtin.target.cpu.arch == .wasm64) void else @import("blockchain/c_api.zig");

// Force the compiler to include these modules' exports by referencing them
comptime {
    // This ensures the exports from these modules are included in the final library (native only)
    const exclude_native_modules = builtin.target.cpu.arch == .wasm32 or builtin.target.cpu.arch == .wasm64;
    if (!exclude_native_modules) {
        _ = state_manager_c_api;
        _ = blockchain_c_api;
    }
}

// Error codes for C API
pub const PRIMITIVES_SUCCESS: c_int = 0;
pub const PRIMITIVES_ERROR_INVALID_HEX: c_int = -1;
pub const PRIMITIVES_ERROR_INVALID_LENGTH: c_int = -2;
pub const PRIMITIVES_ERROR_INVALID_CHECKSUM: c_int = -3;
pub const PRIMITIVES_ERROR_OUT_OF_MEMORY: c_int = -4;
pub const PRIMITIVES_ERROR_INVALID_INPUT: c_int = -5;
pub const PRIMITIVES_ERROR_INVALID_SIGNATURE: c_int = -6;
pub const PRIMITIVES_ERROR_INVALID_SELECTOR: c_int = -7;
pub const PRIMITIVES_ERROR_UNSUPPORTED_TYPE: c_int = -8;
pub const PRIMITIVES_ERROR_MAX_LENGTH_EXCEEDED: c_int = -9;
pub const PRIMITIVES_ERROR_ACCESS_LIST_INVALID: c_int = -10;
pub const PRIMITIVES_ERROR_AUTHORIZATION_INVALID: c_int = -11;

// C-compatible Address type (20 bytes)
pub const PrimitivesAddress = extern struct {
    bytes: [20]u8,
};

// C-compatible Hash type (32 bytes)
pub const PrimitivesHash = extern struct {
    bytes: [32]u8,
};

// C-compatible U256 type (32 bytes, big-endian)
pub const PrimitivesU256 = extern struct {
    bytes: [32]u8,
};

// ============================================================================
// Address API
// ============================================================================

/// Create address from hex string (with or without 0x prefix)
/// Returns PRIMITIVES_SUCCESS on success
export fn primitives_address_from_hex(
    hex: [*:0]const u8,
    out_address: *PrimitivesAddress,
) c_int {
    const hex_slice = std.mem.span(hex);
    const addr = primitives.Address.fromHex(hex_slice) catch {
        return PRIMITIVES_ERROR_INVALID_HEX;
    };
    @memcpy(&out_address.bytes, &addr.bytes);
    return PRIMITIVES_SUCCESS;
}

/// Convert address to hex string (42 bytes: "0x" + 40 hex chars)
/// buf must be at least 42 bytes
export fn primitives_address_to_hex(
    address: *const PrimitivesAddress,
    buf: [*]u8,
) c_int {
    const addr = primitives.Address{ .bytes = address.bytes };
    const hex = addr.toHex();
    @memcpy(buf[0..42], &hex);
    return PRIMITIVES_SUCCESS;
}

/// Convert address to checksummed hex (EIP-55)
/// buf must be at least 42 bytes
export fn primitives_address_to_checksum_hex(
    address: *const PrimitivesAddress,
    buf: [*]u8,
) c_int {
    const addr = primitives.Address{ .bytes = address.bytes };
    const hex = primitives.Address.toChecksummed(addr);
    @memcpy(buf[0..42], &hex);
    return PRIMITIVES_SUCCESS;
}

/// Check if address is zero address
export fn primitives_address_is_zero(
    address: *const PrimitivesAddress,
) bool {
    const addr = primitives.Address{ .bytes = address.bytes };
    return addr.isZero();
}

/// Compare two addresses for equality
export fn primitives_address_equals(
    a: *const PrimitivesAddress,
    b: *const PrimitivesAddress,
) bool {
    const addr_a = primitives.Address{ .bytes = a.bytes };
    const addr_b = primitives.Address{ .bytes = b.bytes };
    return addr_a.equals(addr_b);
}

/// Validate EIP-55 checksum
export fn primitives_address_validate_checksum(
    hex: [*:0]const u8,
) bool {
    const hex_slice = std.mem.span(hex);
    return primitives.Address.isValidChecksum(hex_slice);
}

// ============================================================================
// Keccak-256 API
// ============================================================================

/// Compute Keccak-256 hash of input data
export fn primitives_keccak256(
    data: [*]const u8,
    data_len: usize,
    out_hash: *PrimitivesHash,
) c_int {
    const input = data[0..data_len];
    const hash = crypto.HashUtils.keccak256(input);
    @memcpy(&out_hash.bytes, &hash);
    return PRIMITIVES_SUCCESS;
}

/// Convert hash to hex string (66 bytes: "0x" + 64 hex chars)
/// buf must be at least 66 bytes
export fn primitives_hash_to_hex(
    hash: *const PrimitivesHash,
    buf: [*]u8,
) c_int {
    const hex = crypto.HashUtils.toHex(hash.bytes);
    @memcpy(buf[0..66], &hex);
    return PRIMITIVES_SUCCESS;
}

/// Create hash from hex string
export fn primitives_hash_from_hex(
    hex: [*:0]const u8,
    out_hash: *PrimitivesHash,
) c_int {
    const hex_slice = std.mem.span(hex);
    const hash = crypto.HashUtils.fromHex(hex_slice) catch {
        return PRIMITIVES_ERROR_INVALID_HEX;
    };
    @memcpy(&out_hash.bytes, &hash);
    return PRIMITIVES_SUCCESS;
}

/// Compare two hashes for equality (constant-time)
export fn primitives_hash_equals(
    a: *const PrimitivesHash,
    b: *const PrimitivesHash,
) bool {
    return crypto.HashUtils.equal(a.bytes, b.bytes);
}

// ============================================================================
// Hex utilities API
// ============================================================================

/// Convert hex string to bytes
/// Returns the number of bytes written, or negative error code
export fn primitives_hex_to_bytes(
    hex: [*:0]const u8,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    const hex_slice = std.mem.span(hex);
    // Decode straight into the caller's buffer: no intermediate copy and no
    // size cap other than buf_len (a 4 KiB scratch buffer used to reject
    // valid inputs above 4096 bytes as INVALID_HEX).
    if (hex_slice.len < 2 or hex_slice[0] != '0' or hex_slice[1] != 'x') return PRIMITIVES_ERROR_INVALID_HEX;
    const digits = hex_slice[2..];
    if (digits.len % 2 != 0) return PRIMITIVES_ERROR_INVALID_HEX;
    const n = digits.len / 2;
    if (n > buf_len) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (n > std.math.maxInt(c_int)) return PRIMITIVES_ERROR_INVALID_LENGTH;
    const bytes = std.fmt.hexToBytes(out_buf[0..n], digits) catch return PRIMITIVES_ERROR_INVALID_HEX;
    return @intCast(bytes.len);
}

/// Convert bytes to hex string
/// Returns the number of characters written (including 0x prefix), or negative error code
export fn primitives_bytes_to_hex(
    data: [*]const u8,
    data_len: usize,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    const input = data[0..data_len];
    // "0x" + 2 chars per byte; the result must also fit the c_int return value
    const required_len = std.math.add(usize, 2, std.math.mul(usize, data_len, 2) catch return PRIMITIVES_ERROR_INVALID_LENGTH) catch return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (required_len > std.math.maxInt(c_int)) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    // Room for the hex digits plus the trailing NUL terminator
    if (buf_len < required_len + 1) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    // Write directly to output buffer without intermediate allocation
    const hex_chars = "0123456789abcdef";
    out_buf[0] = '0';
    out_buf[1] = 'x';

    for (input, 0..) |byte, i| {
        out_buf[2 + i * 2] = hex_chars[byte >> 4];
        out_buf[2 + i * 2 + 1] = hex_chars[byte & 0x0F];
    }

    // Add null terminator (caller allocated space for it)
    out_buf[required_len] = 0;

    return @intCast(required_len);
}

// ============================================================================
// U256 utilities API
// ============================================================================

/// Parse u256 from hex string
export fn primitives_u256_from_hex(
    hex: [*:0]const u8,
    out_u256: *PrimitivesU256,
) c_int {
    const hex_slice = std.mem.span(hex);
    const value = primitives.Hex.hexToU256(hex_slice) catch {
        return PRIMITIVES_ERROR_INVALID_HEX;
    };

    // Convert u256 to big-endian bytes
    var bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &bytes, value, .big);
    @memcpy(&out_u256.bytes, &bytes);
    return PRIMITIVES_SUCCESS;
}

/// Convert u256 to hex string (66 bytes: "0x" + 64 hex chars)
export fn primitives_u256_to_hex(
    value_u256: *const PrimitivesU256,
    buf: [*]u8,
    buf_len: usize,
) c_int {
    if (buf_len < 66) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    const value = std.mem.readInt(u256, &value_u256.bytes, .big);

    // Format as padded hex: 0x + 64 hex chars
    buf[0] = '0';
    buf[1] = 'x';

    const hex_chars = "0123456789abcdef";
    var i: usize = 0;
    while (i < 64) : (i += 1) {
        const shift = @as(u8, @intCast((63 - i) * 4));
        const nibble = @as(u8, @intCast((value >> shift) & 0xF));
        buf[2 + i] = hex_chars[nibble];
    }

    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// EIP-191 Personal Message Signing
// ============================================================================

/// Hash a message using EIP-191 personal message format
export fn primitives_eip191_hash_message(
    message: [*]const u8,
    message_len: usize,
    out_hash: *PrimitivesHash,
) c_int {
    const msg = message[0..message_len];

    // Use a heap allocator to support large messages (up to 1MB+)
    // FixedBufferAllocator with small stack buffers caused OOM for >5KB
    const allocator = std.heap.page_allocator;

    const hash = crypto.HashUtils.eip191HashMessage(msg, allocator) catch {
        return PRIMITIVES_ERROR_OUT_OF_MEMORY;
    };
    @memcpy(&out_hash.bytes, &hash);
    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// Address derivation
// ============================================================================

/// Calculate CREATE contract address (from sender and nonce)
export fn primitives_calculate_create_address(
    sender: *const PrimitivesAddress,
    nonce: u64,
    out_address: *PrimitivesAddress,
) c_int {
    const sender_addr = primitives.Address{ .bytes = sender.bytes };

    var stack_buf: [1024]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
    const allocator = fba.allocator();

    const addr = primitives.Address.calculateCreateAddress(allocator, sender_addr, nonce) catch {
        return PRIMITIVES_ERROR_OUT_OF_MEMORY;
    };

    @memcpy(&out_address.bytes, &addr.bytes);
    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// Cryptographic Signatures (secp256k1)
// ============================================================================

/// Signature structure for C API (65 bytes: r + s + v)
pub const PrimitivesSignature = extern struct {
    r: [32]u8,
    s: [32]u8,
    v: u8,
};

/// Recover public key from ECDSA signature
/// Returns PRIMITIVES_SUCCESS on success
export fn primitives_secp256k1_recover_pubkey(
    message_hash: *const [32]u8,
    r: *const [32]u8,
    s: *const [32]u8,
    v: u8,
    out_pubkey: *[64]u8,
) c_int {
    const pubkey = crypto.secp256k1.recoverPubkey(message_hash, r, s, v) catch {
        return PRIMITIVES_ERROR_INVALID_SIGNATURE;
    };
    @memcpy(out_pubkey, &pubkey);
    return PRIMITIVES_SUCCESS;
}

/// Recover Ethereum address from ECDSA signature
export fn primitives_secp256k1_recover_address(
    message_hash: *const [32]u8,
    r: *const [32]u8,
    s: *const [32]u8,
    v: u8,
    out_address: *PrimitivesAddress,
) c_int {
    // Parse r and s as u256 (big-endian)
    const r_u256 = std.mem.readInt(u256, r, .big);
    const s_u256 = std.mem.readInt(u256, s, .big);

    // Convert v to recovery ID (handle both 0-1 and 27-28 formats)
    var recovery_id: u8 = undefined;
    if (v >= 27 and v <= 28) {
        recovery_id = v - 27;
    } else if (v <= 1) {
        recovery_id = v;
    } else {
        return PRIMITIVES_ERROR_INVALID_SIGNATURE;
    }

    const addr = crypto.secp256k1.unauditedRecoverAddress(
        message_hash,
        recovery_id,
        r_u256,
        s_u256,
    ) catch {
        return PRIMITIVES_ERROR_INVALID_SIGNATURE;
    };

    @memcpy(&out_address.bytes, &addr.bytes);
    return PRIMITIVES_SUCCESS;
}

/// Derive public key from private key
export fn primitives_secp256k1_pubkey_from_private(
    private_key: *const [32]u8,
    out_pubkey: *[64]u8,
) c_int {
    // Use generator point and scalar multiplication
    const G = crypto.secp256k1.AffinePoint.generator();
    const scalar = std.mem.readInt(u256, private_key, .big);

    if (scalar == 0 or scalar >= crypto.secp256k1.SECP256K1_N) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    const pubkey_point = G.scalarMul(scalar);

    if (pubkey_point.infinity or !pubkey_point.isOnCurve()) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    // Serialize public key as uncompressed (x || y)
    std.mem.writeInt(u256, out_pubkey[0..32], pubkey_point.x, .big);
    std.mem.writeInt(u256, out_pubkey[32..64], pubkey_point.y, .big);

    return PRIMITIVES_SUCCESS;
}

/// Validate ECDSA signature components
export fn primitives_secp256k1_validate_signature(
    r: *const [32]u8,
    s: *const [32]u8,
) bool {
    const r_u256 = std.mem.readInt(u256, r, .big);
    const s_u256 = std.mem.readInt(u256, s, .big);

    return crypto.secp256k1.unauditedValidateSignature(r_u256, s_u256);
}

// ============================================================================
// WASM-specific secp256k1 functions (inline to avoid module conflicts)
// ============================================================================

/// Sign message hash with private key (WASM + native FFI variant).
/// Delegates to the RFC 6979 signer so every backend (Pure TS, WASM, native,
/// viem/ox/ethers) produces the same low-s signature for the same input.
/// Writes r || s to sig_ptr and the recovery id (0/1) to recid_ptr.
export fn secp256k1Sign(
    msgHash_ptr: [*]const u8,
    privKey_ptr: [*]const u8,
    sig_ptr: [*]u8,
    recid_ptr: [*]u8,
) c_int {
    const sig = crypto.Crypto.unaudited_signHash(msgHash_ptr[0..32].*, privKey_ptr[0..32].*) catch return 1;
    std.mem.writeInt(u256, sig_ptr[0..32], sig.r, .big);
    std.mem.writeInt(u256, sig_ptr[32..64], sig.s, .big);
    recid_ptr[0] = sig.recoveryId();
    return 0;
}

/// Verify signature (WASM variant)
export fn secp256k1Verify(
    msgHash_ptr: [*]const u8,
    sig_ptr: [*]const u8,
    pubKey_ptr: [*]const u8,
) c_int {
    const msgHash = msgHash_ptr[0..32];
    const r_bytes = sig_ptr[0..32];
    const s_bytes = sig_ptr[32..64];

    const r = std.mem.readInt(u256, r_bytes, .big);
    const s = std.mem.readInt(u256, s_bytes, .big);

    if (!crypto.secp256k1.unauditedValidateSignature(r, s)) return 0;

    const x = std.mem.readInt(u256, pubKey_ptr[0..32], .big);
    const y = std.mem.readInt(u256, pubKey_ptr[32..64], .big);
    const pub_key = crypto.secp256k1.AffinePoint{ .x = x, .y = y, .infinity = false };

    if (!pub_key.isOnCurve()) return 0;

    var hash_array: [32]u8 = undefined;
    @memcpy(&hash_array, msgHash);

    // Use the tested verifySignature function
    if (crypto.secp256k1.verifySignature(hash_array, r, s, pub_key)) {
        return 1;
    }
    return 0;
}

/// Recover public key from signature (WASM variant)
export fn secp256k1Recover(
    msgHash_ptr: [*]const u8,
    sig_ptr: [*]const u8,
    recid: u8,
    pubKey_ptr: [*]u8,
) c_int {
    const msgHash = msgHash_ptr[0..32];
    const r_bytes = sig_ptr[0..32];
    const s_bytes = sig_ptr[32..64];

    const pub_key = crypto.secp256k1.recoverPubkey(msgHash, r_bytes, s_bytes, recid + 27) catch {
        return 1;
    };

    @memcpy(pubKey_ptr[0..64], &pub_key);
    return 0;
}

/// Derive public key from private key (WASM variant)
export fn secp256k1DerivePublicKey(
    privKey_ptr: [*]const u8,
    pubKey_ptr: [*]u8,
) c_int {
    return if (primitives_secp256k1_pubkey_from_private(privKey_ptr[0..32], pubKey_ptr[0..64]) == PRIMITIVES_SUCCESS) 0 else 1;
}

// ============================================================================
// Hash Algorithms (SHA256, RIPEMD160)
// ============================================================================

/// Compute SHA256 hash of input data
export fn primitives_sha256(
    data: [*]const u8,
    data_len: usize,
    out_hash: *[32]u8,
) c_int {
    const input = data[0..data_len];
    crypto.HashAlgorithms.SHA256.hash(input, out_hash) catch {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    };
    return PRIMITIVES_SUCCESS;
}

/// Compute RIPEMD160 hash of input data
export fn primitives_ripemd160(
    data: [*]const u8,
    data_len: usize,
    out_hash: *[20]u8,
) c_int {
    const input = data[0..data_len];
    crypto.HashAlgorithms.RIPEMD160.hash(input, out_hash) catch {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    };
    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// RLP Encoding/Decoding
// ============================================================================

/// Encode bytes as RLP
/// Returns the number of bytes written, or negative error code
export fn primitives_rlp_encode_bytes(
    data: [*]const u8,
    data_len: usize,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    const input = data[0..data_len];

    // Use larger stack buffer for WASM (2MB) since web environments have more memory
    // Native C builds use smaller 4KB buffer for embedded/constrained environments
    const is_wasm = builtin.target.cpu.arch == .wasm32 or builtin.target.cpu.arch == .wasm64;
    if (is_wasm) {
        var stack_buf: [2 * 1024 * 1024]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
        const allocator = fba.allocator();

        const encoded = primitives.Rlp.encodeBytes(allocator, input) catch {
            return PRIMITIVES_ERROR_OUT_OF_MEMORY;
        };
        defer allocator.free(encoded);

        if (encoded.len > buf_len) {
            return PRIMITIVES_ERROR_INVALID_LENGTH;
        }

        @memcpy(out_buf[0..encoded.len], encoded);
        return @intCast(encoded.len);
    } else {
        var stack_buf: [4096]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
        const allocator = fba.allocator();

        const encoded = primitives.Rlp.encodeBytes(allocator, input) catch {
            return PRIMITIVES_ERROR_OUT_OF_MEMORY;
        };
        defer allocator.free(encoded);

        if (encoded.len > buf_len) {
            return PRIMITIVES_ERROR_INVALID_LENGTH;
        }

        @memcpy(out_buf[0..encoded.len], encoded);
        return @intCast(encoded.len);
    }
}

/// Encode unsigned integer as RLP
/// value_bytes must be 32 bytes (big-endian u256)
export fn primitives_rlp_encode_uint(
    value_bytes: *const [32]u8,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    const value = std.mem.readInt(u256, value_bytes, .big);

    var stack_buf: [512]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
    const allocator = fba.allocator();

    // Convert u256 to minimal bytes
    var value_buf: [32]u8 = undefined;
    std.mem.writeInt(u256, &value_buf, value, .big);

    // Find first non-zero byte
    var start: usize = 0;
    while (start < 32 and value_buf[start] == 0) : (start += 1) {}

    const minimal_bytes = if (start == 32) &[_]u8{} else value_buf[start..];

    const encoded = primitives.Rlp.encodeBytes(allocator, minimal_bytes) catch {
        return PRIMITIVES_ERROR_OUT_OF_MEMORY;
    };
    defer allocator.free(encoded);

    if (encoded.len > buf_len) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_buf[0..encoded.len], encoded);
    return @intCast(encoded.len);
}

/// Convert RLP bytes to hex string
export fn primitives_rlp_to_hex(
    rlp_data: [*]const u8,
    rlp_len: usize,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    const input = rlp_data[0..rlp_len];

    var stack_buf: [8192]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
    const allocator = fba.allocator();

    const hex = primitives.Rlp.bytesToHex(allocator, input) catch {
        return PRIMITIVES_ERROR_OUT_OF_MEMORY;
    };
    defer allocator.free(hex);

    if (hex.len > buf_len) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_buf[0..hex.len], hex);
    return @intCast(hex.len);
}

/// Convert hex string to RLP bytes
export fn primitives_rlp_from_hex(
    hex: [*:0]const u8,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    const hex_slice = std.mem.span(hex);

    var stack_buf: [8192]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
    const allocator = fba.allocator();

    const bytes = primitives.Rlp.hexToBytes(allocator, hex_slice) catch {
        return PRIMITIVES_ERROR_INVALID_HEX;
    };
    defer allocator.free(bytes);

    if (bytes.len > buf_len) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_buf[0..bytes.len], bytes);
    return @intCast(bytes.len);
}

// ============================================================================
// Transaction Operations
// ============================================================================

/// Detect transaction type from serialized data
/// Returns type (0-4) or negative error code
export fn primitives_tx_detect_type(
    data: [*]const u8,
    data_len: usize,
) c_int {
    // An empty buffer is not a transaction; never report it as legacy.
    if (data_len == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    const input = data[0..data_len];
    const tx_type = primitives.Transaction.detectTransactionType(input) catch {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    };

    return switch (tx_type) {
        .legacy => 0,
        .eip2930 => 1,
        .eip1559 => 2,
        .eip4844 => 3,
        .eip7702 => 4,
    };
}

// ============================================================================
// Signature Utilities
// ============================================================================

/// Normalize signature to canonical form (low-s)
/// Modifies signature in-place if needed
/// Returns true if normalization was performed
export fn primitives_signature_normalize(
    r: *[32]u8,
    s: *[32]u8,
) bool {
    _ = r; // r is not needed for normalization, only s
    const s_u256 = std.mem.readInt(u256, s, .big);

    // Check if s is in the upper half of the curve order
    const half_n = crypto.secp256k1.SECP256K1_N / 2;

    if (s_u256 > half_n) {
        // Normalize: s' = N - s
        const normalized_s = crypto.secp256k1.SECP256K1_N - s_u256;
        std.mem.writeInt(u256, s, normalized_s, .big);
        return true;
    }

    return false;
}

/// Check if signature is in canonical form
export fn primitives_signature_is_canonical(
    r: *const [32]u8,
    s: *const [32]u8,
) bool {
    const r_u256 = std.mem.readInt(u256, r, .big);
    const s_u256 = std.mem.readInt(u256, s, .big);

    return crypto.secp256k1.unauditedValidateSignature(r_u256, s_u256);
}

/// Parse signature from DER or compact format
/// Input: 64 or 65 byte signature (r + s + optional v)
/// Output: r, s, v components
export fn primitives_signature_parse(
    sig_data: [*]const u8,
    sig_len: usize,
    out_r: *[32]u8,
    out_s: *[32]u8,
    out_v: *u8,
) c_int {
    if (sig_len == 64) {
        // Compact format: r(32) + s(32)
        @memcpy(out_r, sig_data[0..32]);
        @memcpy(out_s, sig_data[32..64]);
        out_v.* = 0; // No v provided
        return PRIMITIVES_SUCCESS;
    } else if (sig_len == 65) {
        // Compact format with v: r(32) + s(32) + v(1)
        @memcpy(out_r, sig_data[0..32]);
        @memcpy(out_s, sig_data[32..64]);
        out_v.* = sig_data[64];
        return PRIMITIVES_SUCCESS;
    } else {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }
}

/// Serialize signature to compact format (64 or 65 bytes)
/// include_v: if true, append v byte to create 65-byte signature
export fn primitives_signature_serialize(
    r: *const [32]u8,
    s: *const [32]u8,
    v: u8,
    include_v: bool,
    out_buf: [*]u8,
) c_int {
    @memcpy(out_buf[0..32], r);
    @memcpy(out_buf[32..64], s);

    if (include_v) {
        out_buf[64] = v;
        return 65;
    }

    return 64;
}

// ============================================================================
// Wallet Generation
// ============================================================================

/// Generate a cryptographically secure random private key
export fn primitives_generate_private_key(
    out_private_key: *[32]u8,
) c_int {
    // Generate random 32 bytes. On WASI use random_get directly so single-threaded
    // WASM builds don't drag in the entire std.Io.Threaded vtable (~56 kB).
    if (builtin.target.os.tag == .wasi) {
        if (std.os.wasi.random_get(out_private_key, out_private_key.len) != .SUCCESS) {
            return PRIMITIVES_ERROR_INVALID_INPUT;
        }
    } else {
        const io = std.Io.Threaded.global_single_threaded.io();
        io.randomSecure(out_private_key) catch return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    // Ensure the key is valid (< secp256k1 curve order)
    const key_value = std.mem.readInt(u256, out_private_key, .big);
    if (key_value == 0 or key_value >= crypto.secp256k1.SECP256K1_N) {
        // Invalid key, regenerate (extremely rare)
        return primitives_generate_private_key(out_private_key);
    }

    return PRIMITIVES_SUCCESS;
}

/// Compress public key from uncompressed format (64 bytes) to compressed (33 bytes)
export fn primitives_compress_public_key(
    uncompressed: *const [64]u8,
    out_compressed: *[33]u8,
) c_int {
    const x_bytes = uncompressed[0..32];
    const y_bytes = uncompressed[32..64];

    const y = std.mem.readInt(u256, y_bytes, .big);

    // Prefix: 0x02 if y is even, 0x03 if y is odd
    out_compressed[0] = if (y & 1 == 0) 0x02 else 0x03;

    // Copy x coordinate
    @memcpy(out_compressed[1..33], x_bytes);

    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// Bytecode Operations
// ============================================================================

/// Analyze bytecode to find valid JUMPDEST locations
/// Returns the number of valid jump destinations found
/// out_jumpdests must have space for at least max_jumpdests u32 values
export fn primitives_bytecode_analyze_jumpdests(
    code: [*]const u8,
    code_len: usize,
    out_jumpdests: [*]u32,
    max_jumpdests: usize,
) c_int {
    const bytecode = code[0..code_len];

    var count: usize = 0;
    var pc: u32 = 0;

    while (pc < bytecode.len and count < max_jumpdests) {
        const opcode = bytecode[pc];

        // Check if this is a JUMPDEST (0x5b)
        if (opcode == 0x5b) {
            out_jumpdests[count] = pc;
            count += 1;
            pc += 1;
        } else if (opcode >= 0x60 and opcode <= 0x7f) {
            // PUSH1-PUSH32: skip immediate data
            const push_size = opcode - 0x5f;
            pc += 1 + push_size;
        } else {
            pc += 1;
        }
    }

    return @intCast(count);
}

/// Check if a position is at a bytecode boundary (not inside PUSH data)
export fn primitives_bytecode_is_boundary(
    code: [*]const u8,
    code_len: usize,
    position: u32,
) bool {
    const bytecode = code[0..code_len];

    if (position >= bytecode.len) {
        return false;
    }

    var pc: u32 = 0;
    while (pc < position) {
        const opcode = bytecode[pc];

        if (opcode >= 0x60 and opcode <= 0x7f) {
            // PUSH1-PUSH32
            const push_size = opcode - 0x5f;
            pc += 1 + push_size;

            // If we jumped past the position, it's inside PUSH data
            if (pc > position) {
                return false;
            }
        } else {
            pc += 1;
        }
    }

    return pc == position;
}

/// Check if a position is a valid JUMPDEST
export fn primitives_bytecode_is_valid_jumpdest(
    code: [*]const u8,
    code_len: usize,
    position: u32,
) bool {
    const bytecode = code[0..code_len];

    // Must be at a boundary
    if (!primitives_bytecode_is_boundary(code, code_len, position)) {
        return false;
    }

    // Must be within bounds and be JUMPDEST opcode
    if (position >= bytecode.len) {
        return false;
    }

    return bytecode[position] == 0x5b;
}

/// Validate bytecode for basic correctness
/// Returns PRIMITIVES_SUCCESS if valid, error code otherwise
export fn primitives_bytecode_validate(
    code: [*]const u8,
    code_len: usize,
) c_int {
    const bytecode = code[0..code_len];

    var pc: usize = 0;
    while (pc < bytecode.len) {
        const opcode = bytecode[pc];

        if (opcode >= 0x60 and opcode <= 0x7f) {
            // PUSH1-PUSH32
            const push_size: usize = opcode - 0x5f;

            // Check if we have enough bytes for the PUSH data
            if (pc + 1 + push_size > bytecode.len) {
                return PRIMITIVES_ERROR_INVALID_INPUT;
            }

            pc += 1 + push_size;
        } else {
            pc += 1;
        }
    }

    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// Solidity Packed Hashing
// ============================================================================

/// Compute keccak256 of tightly packed arguments
/// This mimics Solidity's abi.encodePacked followed by keccak256
export fn primitives_solidity_keccak256(
    packed_data: [*]const u8,
    data_len: usize,
    out_hash: *PrimitivesHash,
) c_int {
    const input = packed_data[0..data_len];
    const hash = crypto.HashUtils.keccak256(input);
    @memcpy(&out_hash.bytes, &hash);
    return PRIMITIVES_SUCCESS;
}

/// Compute SHA256 of tightly packed arguments
export fn primitives_solidity_sha256(
    packed_data: [*]const u8,
    data_len: usize,
    out_hash: *[32]u8,
) c_int {
    const input = packed_data[0..data_len];
    crypto.HashAlgorithms.SHA256.hash(input, out_hash) catch {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    };
    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// Additional Hash Algorithms
// ============================================================================

/// Compute Blake2b hash (for EIP-152)
export fn primitives_blake2b(
    data: [*]const u8,
    data_len: usize,
    out_hash: *[64]u8,
) c_int {
    const input = data[0..data_len];
    crypto.Blake2.hashVariable(input, out_hash) catch return PRIMITIVES_ERROR_INVALID_INPUT;
    return PRIMITIVES_SUCCESS;
}

/// Compute BLAKE2b with a variable digest length (1..=64 bytes).
/// The length is encoded in the BLAKE2b parameter block (RFC 7693), so the
/// result is NOT a truncated BLAKE2b-512 digest.
/// Returns PRIMITIVES_ERROR_INVALID_INPUT when out_len is 0 or > 64.
/// Same symbol and signature as crypto/blake2_c.zig so the WASM loader's
/// `exports.blake2Hash` path works against the full primitives build.
export fn blake2Hash(
    data: [*]const u8,
    data_len: usize,
    out_hash: [*]u8,
    out_len: usize,
) c_int {
    if (out_len == 0 or out_len > 64) return PRIMITIVES_ERROR_INVALID_INPUT;
    crypto.Blake2.hashVariable(data[0..data_len], out_hash[0..out_len]) catch return PRIMITIVES_ERROR_INVALID_INPUT;
    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// CREATE2 Address Calculation
// ============================================================================

/// Calculate CREATE2 contract address
/// Formula: keccak256(0xff ++ sender ++ salt ++ keccak256(init_code))[12:]
export fn primitives_calculate_create2_address(
    sender: *const PrimitivesAddress,
    salt: *const [32]u8,
    init_code: [*]const u8,
    init_code_len: usize,
    out_address: *PrimitivesAddress,
) c_int {
    const sender_addr = primitives.Address{ .bytes = sender.bytes };
    const salt_u256 = std.mem.readInt(u256, salt, .big);
    const code = init_code[0..init_code_len];

    var stack_buf: [4096]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
    const allocator = fba.allocator();

    const addr = primitives.Address.calculateCreate2Address(
        allocator,
        sender_addr,
        salt_u256,
        code,
    ) catch {
        return PRIMITIVES_ERROR_OUT_OF_MEMORY;
    };

    @memcpy(&out_address.bytes, &addr.bytes);
    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// ABI Encoding/Decoding API
// ============================================================================

/// Compute function selector from signature
/// signature: null-terminated string (e.g., "transfer(address,uint256)")
/// out_selector: 4-byte buffer for selector output
export fn primitives_abi_compute_selector(
    signature: [*:0]const u8,
    out_selector: *[4]u8,
) c_int {
    const sig_slice = std.mem.span(signature);
    const selector = primitives.Abi.computeSelector(sig_slice);
    @memcpy(out_selector, &selector);
    return PRIMITIVES_SUCCESS;
}

/// Parse ABI type from string representation
/// Returns AbiType or error
fn parseAbiType(allocator: std.mem.Allocator, type_str: []const u8) !primitives.Abi.AbiType {
    _ = allocator;

    // Check for array types FIRST (before uint/int/bytes checks which use startsWith)
    if (std.mem.eql(u8, type_str, "uint256[]")) return .@"uint256[]";
    if (std.mem.eql(u8, type_str, "bytes32[]")) return .@"bytes32[]";
    if (std.mem.eql(u8, type_str, "address[]")) return .@"address[]";
    if (std.mem.eql(u8, type_str, "string[]")) return .@"string[]";
    if (std.mem.eql(u8, type_str, "bool[]")) return .@"bool[]";

    // Basic types
    if (std.mem.eql(u8, type_str, "address")) return .address;
    if (std.mem.eql(u8, type_str, "bool")) return .bool;
    if (std.mem.eql(u8, type_str, "string")) return .string;
    if (std.mem.eql(u8, type_str, "bytes")) return .bytes;

    // Check for uint types (uint8, uint16, ..., uint256)
    if (std.mem.startsWith(u8, type_str, "uint")) {
        const bits_str = type_str[4..];
        if (bits_str.len == 0) return .uint256; // default uint = uint256
        const bits = std.fmt.parseInt(u16, bits_str, 10) catch return error.InvalidType;
        return switch (bits) {
            8 => .uint8,
            16 => .uint16,
            32 => .uint32,
            64 => .uint64,
            128 => .uint128,
            256 => .uint256,
            else => error.InvalidType,
        };
    }

    // Check for int types (int8, int16, ..., int256)
    if (std.mem.startsWith(u8, type_str, "int")) {
        const bits_str = type_str[3..];
        if (bits_str.len == 0) return .int256; // default int = int256
        const bits = std.fmt.parseInt(u16, bits_str, 10) catch return error.InvalidType;
        return switch (bits) {
            8 => .int8,
            16 => .int16,
            32 => .int32,
            64 => .int64,
            128 => .int128,
            256 => .int256,
            else => error.InvalidType,
        };
    }

    // Check for bytesN (bytes1, bytes2, ..., bytes32)
    if (std.mem.startsWith(u8, type_str, "bytes")) {
        const n_str = type_str[5..];
        if (n_str.len > 0) {
            const n = std.fmt.parseInt(u8, n_str, 10) catch return error.InvalidType;
            return switch (n) {
                1 => .bytes1,
                2 => .bytes2,
                3 => .bytes3,
                4 => .bytes4,
                8 => .bytes8,
                16 => .bytes16,
                32 => .bytes32,
                else => error.InvalidType,
            };
        }
    }

    return error.UnsupportedType;
}

/// Helper to parse ABI value from JSON-like string format
/// Format examples:
/// - address: "0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb"
/// - uint256: "42" or "0x2a"
/// - bool: "true" or "false"
/// - string: "hello world"
/// - bytes: "0x1234"
fn parseU256Str(s: []const u8) !u256 {
    if (s.len == 0) return error.InvalidData;
    const is_hex = s.len >= 2 and s[0] == '0' and (s[1] == 'x' or s[1] == 'X');
    const digits = if (is_hex) s[2..] else s;
    if (digits.len == 0) return error.InvalidData;
    const base: u256 = if (is_hex) 16 else 10;
    var acc: u256 = 0;
    for (digits) |ch| {
        const d: u8 = switch (ch) {
            '0'...'9' => ch - '0',
            'a'...'f' => if (is_hex) ch - 'a' + 10 else return error.InvalidData,
            'A'...'F' => if (is_hex) ch - 'A' + 10 else return error.InvalidData,
            else => return error.InvalidData,
        };
        acc = std.math.mul(u256, acc, base) catch return error.InvalidData;
        acc = std.math.add(u256, acc, d) catch return error.InvalidData;
    }
    return acc;
}

fn parseI256Str(s: []const u8) !i256 {
    if (s.len == 0) return error.InvalidData;
    const neg = s[0] == '-';
    const body = if (neg) s[1..] else s;
    const mag = try parseU256Str(body);
    const max_pos: u256 = @as(u256, std.math.maxInt(i256));
    if (neg) {
        if (mag > max_pos + 1) return error.InvalidData;
        return @bitCast(0 -% mag);
    }
    if (mag > max_pos) return error.InvalidData;
    return @intCast(mag);
}

fn parseAbiValue(allocator: std.mem.Allocator, abi_type: primitives.Abi.AbiType, value_str: []const u8) !primitives.Abi.AbiValue {
    switch (abi_type) {
        .address => {
            const addr = primitives.Address.fromHex(value_str) catch return error.InvalidData;
            return .{ .address = addr };
        },
        .bool => {
            if (std.mem.eql(u8, value_str, "true")) return .{ .bool = true };
            if (std.mem.eql(u8, value_str, "false")) return .{ .bool = false };
            return error.InvalidData;
        },
        .uint8, .uint16, .uint32, .uint64, .uint128, .uint256 => {
            const val = try parseU256Str(value_str);
            return .{ .uint256 = val };
        },
        .int8, .int16, .int32, .int64, .int128, .int256 => {
            const val = try parseI256Str(value_str);
            return .{ .int256 = val };
        },
        .string => {
            // value_str borrows the caller's JSON; freeAbiValue frees through
            // `allocator`, so the value must own an allocator copy.
            return .{ .string = try allocator.dupe(u8, value_str) };
        },
        .bytes => {
            var stack_buf: [1024]u8 = undefined;
            var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
            const temp_allocator = fba.allocator();

            const bytes = primitives.Hex.hexToBytes(temp_allocator, value_str) catch return error.InvalidData;
            defer temp_allocator.free(bytes);

            // Copy to provided allocator
            const bytes_copy = try allocator.alloc(u8, bytes.len);
            @memcpy(bytes_copy, bytes);
            return .{ .bytes = bytes_copy };
        },
        .bytes1, .bytes2, .bytes3, .bytes4, .bytes8, .bytes16, .bytes32 => {
            var stack_buf: [1024]u8 = undefined;
            var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
            const temp_allocator = fba.allocator();

            const bytes = primitives.Hex.hexToBytes(temp_allocator, value_str) catch return error.InvalidData;
            defer temp_allocator.free(bytes);

            // Return appropriate fixed bytes type
            return switch (abi_type) {
                .bytes32 => blk: {
                    if (bytes.len != 32) return error.InvalidData;
                    var arr: [32]u8 = undefined;
                    @memcpy(&arr, bytes);
                    break :blk .{ .bytes32 = arr };
                },
                .bytes4 => blk: {
                    if (bytes.len != 4) return error.InvalidData;
                    var arr: [4]u8 = undefined;
                    @memcpy(&arr, bytes);
                    break :blk .{ .bytes4 = arr };
                },
                else => error.UnsupportedType,
            };
        },
        else => return error.UnsupportedType,
    }
}

/// Encode ABI parameters
/// types_json: JSON array of type strings, e.g., ["address","uint256","bool"]
/// values_json: JSON array of value strings, e.g., ["0x...", "42", "true"]
/// out_buf: output buffer for encoded data
/// buf_len: size of output buffer
/// Returns: number of bytes written, or negative error code
export fn primitives_abi_encode_parameters(
    types_json: [*:0]const u8,
    values_json: [*:0]const u8,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    const types_str = std.mem.span(types_json);
    const values_str = std.mem.span(values_json);

    const is_wasm = builtin.target.cpu.arch == .wasm32 or builtin.target.cpu.arch == .wasm64;
    if (is_wasm) {
        var stack_buf: [2 * 1024 * 1024]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
        const allocator = fba.allocator();

        return abiEncodeParametersImpl(allocator, types_str, values_str, out_buf, buf_len);
    } else {
        var stack_buf: [8192]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
        const allocator = fba.allocator();

        return abiEncodeParametersImpl(allocator, types_str, values_str, out_buf, buf_len);
    }
}

fn abiEncodeParametersImpl(
    allocator: std.mem.Allocator,
    types_str: []const u8,
    values_str: []const u8,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    // Simple JSON parsing for array of strings
    // Expected format: ["type1","type2",...] and ["value1","value2",...]

    // Parse types array
    var types_list = std.array_list.AlignedManaged(primitives.Abi.AbiType, null).init(allocator);
    defer types_list.deinit();

    if (!parseJsonTypeArray(allocator, types_str, &types_list)) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    // Parse values array
    var values_strs = std.array_list.AlignedManaged([]const u8, null).init(allocator);
    defer values_strs.deinit();

    if (!parseJsonStringValueArray(values_str, &values_strs)) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    if (types_list.items.len != values_strs.items.len) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    // Parse ABI values
    var abi_values = std.array_list.AlignedManaged(primitives.Abi.AbiValue, null).init(allocator);
    defer {
        for (abi_values.items) |*v| {
            freeAbiValue(allocator, v);
        }
        abi_values.deinit();
    }

    for (types_list.items, values_strs.items) |abi_type, value_str| {
        const abi_value = parseAbiValue(allocator, abi_type, value_str) catch {
            return PRIMITIVES_ERROR_INVALID_INPUT;
        };
        abi_values.append(abi_value) catch {
            return PRIMITIVES_ERROR_OUT_OF_MEMORY;
        };
    }

    // Encode
    const encoded = primitives.Abi.encodeAbiParameters(allocator, abi_values.items) catch |err| {
        return switch (err) {
            error.OutOfMemory => PRIMITIVES_ERROR_OUT_OF_MEMORY,
            error.MaxLengthExceeded => PRIMITIVES_ERROR_MAX_LENGTH_EXCEEDED,
            else => PRIMITIVES_ERROR_INVALID_INPUT,
        };
    };
    defer allocator.free(encoded);

    if (encoded.len > buf_len) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_buf[0..encoded.len], encoded);
    return @intCast(encoded.len);
}

/// Decode ABI parameters
/// data: encoded ABI data
/// data_len: length of encoded data
/// types_json: JSON array of type strings
/// out_buf: output buffer for JSON-encoded values
/// buf_len: size of output buffer
/// Returns: number of bytes written to out_buf, or negative error code
export fn primitives_abi_decode_parameters(
    data: [*]const u8,
    data_len: usize,
    types_json: [*:0]const u8,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    const data_slice = data[0..data_len];
    const types_str = std.mem.span(types_json);

    const is_wasm = builtin.target.cpu.arch == .wasm32 or builtin.target.cpu.arch == .wasm64;
    if (is_wasm) {
        var stack_buf: [2 * 1024 * 1024]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
        const allocator = fba.allocator();

        return abiDecodeParametersImpl(allocator, data_slice, types_str, out_buf, buf_len);
    } else {
        var stack_buf: [8192]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
        const allocator = fba.allocator();

        return abiDecodeParametersImpl(allocator, data_slice, types_str, out_buf, buf_len);
    }
}

fn abiDecodeParametersImpl(
    allocator: std.mem.Allocator,
    data: []const u8,
    types_str: []const u8,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    // Parse types array
    var types_list = std.array_list.AlignedManaged(primitives.Abi.AbiType, null).init(allocator);
    defer types_list.deinit();

    if (!parseJsonTypeArray(allocator, types_str, &types_list)) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    // Decode
    const decoded = primitives.Abi.decodeAbiParameters(allocator, data, types_list.items) catch |err| {
        return switch (err) {
            error.OutOfMemory => PRIMITIVES_ERROR_OUT_OF_MEMORY,
            error.InvalidData => PRIMITIVES_ERROR_INVALID_INPUT,
            error.DataTooSmall => PRIMITIVES_ERROR_INVALID_LENGTH,
            else => PRIMITIVES_ERROR_INVALID_INPUT,
        };
    };
    defer {
        for (decoded) |*v| {
            freeAbiValue(allocator, v);
        }
        allocator.free(decoded);
    }

    // Convert decoded values to JSON string array
    const json_result = formatAbiValuesToJson(allocator, decoded) catch {
        return PRIMITIVES_ERROR_OUT_OF_MEMORY;
    };
    defer allocator.free(json_result);

    if (json_result.len > buf_len) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_buf[0..json_result.len], json_result);
    return @intCast(json_result.len);
}

/// Helper: Parse JSON string array into ArrayList of AbiType
fn parseJsonTypeArray(
    allocator: std.mem.Allocator,
    json_str: []const u8,
    list: *std.array_list.AlignedManaged(primitives.Abi.AbiType, null),
) bool {
    var str = json_str;
    // Trim whitespace
    while (str.len > 0 and std.mem.indexOfScalar(u8, " \t\n\r", str[0]) != null) {
        str = str[1..];
    }

    if (str.len < 2 or str[0] != '[') return false;
    str = str[1..]; // Skip '['

    while (true) {
        // Trim whitespace
        while (str.len > 0 and std.mem.indexOfScalar(u8, " \t\n\r", str[0]) != null) {
            str = str[1..];
        }

        if (str.len == 0) return false;
        if (str[0] == ']') break;

        // Parse string element
        if (str[0] != '"') return false;
        str = str[1..]; // Skip opening quote

        const end_quote = std.mem.indexOfScalar(u8, str, '"') orelse return false;
        const element = str[0..end_quote];
        str = str[end_quote + 1 ..]; // Skip element and closing quote

        // Parse and append AbiType
        const abi_type = parseAbiType(allocator, element) catch return false;
        list.append(abi_type) catch return false;

        // Trim whitespace
        while (str.len > 0 and std.mem.indexOfScalar(u8, " \t\n\r", str[0]) != null) {
            str = str[1..];
        }

        if (str.len == 0) return false;
        if (str[0] == ',') {
            str = str[1..]; // Skip comma
            continue;
        }
        if (str[0] == ']') break;
        return false;
    }

    return true;
}

/// Helper: Parse JSON string array into ArrayList of string slices
fn parseJsonStringValueArray(
    json_str: []const u8,
    list: *std.array_list.AlignedManaged([]const u8, null),
) bool {
    var str = json_str;
    // Trim whitespace
    while (str.len > 0 and std.mem.indexOfScalar(u8, " \t\n\r", str[0]) != null) {
        str = str[1..];
    }

    if (str.len < 2 or str[0] != '[') return false;
    str = str[1..]; // Skip '['

    while (true) {
        // Trim whitespace
        while (str.len > 0 and std.mem.indexOfScalar(u8, " \t\n\r", str[0]) != null) {
            str = str[1..];
        }

        if (str.len == 0) return false;
        if (str[0] == ']') break;

        // Parse string element
        if (str[0] != '"') return false;
        str = str[1..]; // Skip opening quote

        const end_quote = std.mem.indexOfScalar(u8, str, '"') orelse return false;
        const element = str[0..end_quote];
        str = str[end_quote + 1 ..]; // Skip element and closing quote

        // Append string slice
        list.append(element) catch return false;

        // Trim whitespace
        while (str.len > 0 and std.mem.indexOfScalar(u8, " \t\n\r", str[0]) != null) {
            str = str[1..];
        }

        if (str.len == 0) return false;
        if (str[0] == ',') {
            str = str[1..]; // Skip comma
            continue;
        }
        if (str[0] == ']') break;
        return false;
    }

    return true;
}

fn appendHexPrefixed(result: *std.array_list.AlignedManaged(u8, null), bytes: []const u8) !void {
    const hex_chars = "0123456789abcdef";
    try result.appendSlice("0x");
    try result.ensureUnusedCapacity(bytes.len * 2);
    for (bytes) |byte| {
        result.appendAssumeCapacity(hex_chars[byte >> 4]);
        result.appendAssumeCapacity(hex_chars[byte & 0x0f]);
    }
}

fn appendU256Dec(result: *std.array_list.AlignedManaged(u8, null), value: u256) !void {
    if (value == 0) {
        try result.append('0');
        return;
    }
    // Divide 4x u64 limbs by 10 to avoid emitting a multi-kB 256-bit software divider in WASM.
    var limbs = [4]u64{
        @truncate(value >> 192),
        @truncate(value >> 128),
        @truncate(value >> 64),
        @truncate(value),
    };
    var buf: [80]u8 = undefined;
    var pos: usize = buf.len;
    while (limbs[0] | limbs[1] | limbs[2] | limbs[3] != 0) {
        var rem: u128 = 0;
        for (&limbs) |*limb| {
            const cur = (rem << 64) | limb.*;
            limb.* = @intCast(cur / 10);
            rem = cur % 10;
        }
        pos -= 1;
        buf[pos] = @as(u8, @intCast(rem)) + '0';
    }
    try result.appendSlice(buf[pos..]);
}

fn appendI256Dec(result: *std.array_list.AlignedManaged(u8, null), value: i256) !void {
    if (value < 0) {
        try result.append('-');
        const mag: u256 = 0 -% @as(u256, @bitCast(value));
        try appendU256Dec(result, mag);
    } else {
        try appendU256Dec(result, @as(u256, @intCast(value)));
    }
}

/// Helper: Format ABI values to JSON string array
fn formatAbiValuesToJson(allocator: std.mem.Allocator, values: []const primitives.Abi.AbiValue) ![]u8 {
    var result = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer result.deinit();

    try result.append('[');

    for (values, 0..) |value, i| {
        if (i > 0) try result.append(',');
        try result.append('"');

        switch (value) {
            inline .uint8, .uint16, .uint32, .uint64, .uint128, .uint256 => |val| {
                try appendU256Dec(&result, @as(u256, val));
            },
            inline .int8, .int16, .int32, .int64, .int128, .int256 => |val| {
                try appendI256Dec(&result, @as(i256, val));
            },
            .address => |addr| {
                const hex = addr.toHex();
                try result.appendSlice(&hex);
            },
            .bool => |b| {
                try result.appendSlice(if (b) "true" else "false");
            },
            .string => |s| {
                try result.appendSlice(s);
            },
            .bytes => |b| {
                try appendHexPrefixed(&result, b);
            },
            inline .bytes1, .bytes2, .bytes3, .bytes4, .bytes8, .bytes16, .bytes32 => |b| {
                try appendHexPrefixed(&result, &b);
            },
            .@"uint256[]" => |arr| {
                result.items.len -= 1; // Remove opening quote added by outer loop
                try result.append('[');
                for (arr, 0..) |val, j| {
                    if (j > 0) try result.append(',');
                    try appendU256Dec(&result, val);
                }
                try result.append(']');
                continue; // Skip the closing quote
            },
            .@"address[]" => |arr| {
                result.items.len -= 1; // Remove opening quote
                try result.append('[');
                for (arr, 0..) |addr, j| {
                    if (j > 0) try result.append(',');
                    try result.append('"');
                    const hex = addr.toHex();
                    try result.appendSlice(&hex);
                    try result.append('"');
                }
                try result.append(']');
                continue;
            },
            .@"bool[]" => |arr| {
                result.items.len -= 1; // Remove opening quote
                try result.append('[');
                for (arr, 0..) |b, j| {
                    if (j > 0) try result.append(',');
                    try result.appendSlice(if (b) "true" else "false");
                }
                try result.append(']');
                continue;
            },
            .@"bytes32[]" => |arr| {
                result.items.len -= 1; // Remove opening quote
                try result.append('[');
                for (arr, 0..) |bytes, j| {
                    if (j > 0) try result.append(',');
                    try result.append('"');
                    try appendHexPrefixed(&result, &bytes);
                    try result.append('"');
                }
                try result.append(']');
                continue;
            },
            .@"string[]" => |arr| {
                result.items.len -= 1; // Remove opening quote
                try result.append('[');
                for (arr, 0..) |s, j| {
                    if (j > 0) try result.append(',');
                    try result.append('"');
                    try result.appendSlice(s);
                    try result.append('"');
                }
                try result.append(']');
                continue;
            },
            else => {
                // For other types, just return "unsupported"
                try result.appendSlice("unsupported");
            },
        }

        try result.append('"');
    }

    try result.append(']');
    return result.toOwnedSlice();
}

/// Helper: Free ABI type (no-op for enum-based AbiType)
fn freeAbiType(allocator: std.mem.Allocator, abi_type: *primitives.Abi.AbiType) void {
    _ = allocator;
    _ = abi_type;
    // AbiType is a simple enum with no heap allocations
}

/// Helper: Free ABI value (if it has allocations)
fn freeAbiValue(allocator: std.mem.Allocator, value: *primitives.Abi.AbiValue) void {
    switch (value.*) {
        .string => |s| allocator.free(s),
        .bytes => |b| allocator.free(b),
        .@"uint256[]" => |arr| allocator.free(arr),
        .@"bytes32[]" => |arr| allocator.free(arr),
        .@"address[]" => |arr| allocator.free(arr),
        .@"bool[]" => |arr| allocator.free(arr),
        .@"string[]" => |arr| {
            for (arr) |s| {
                allocator.free(s);
            }
            allocator.free(arr);
        },
        .@"uint256[][]" => |arr| {
            for (arr) |inner| {
                allocator.free(inner);
            }
            allocator.free(arr);
        },
        else => {},
    }
}

/// Encode function data (selector + parameters)
/// signature: function signature string (e.g., "transfer(address,uint256)")
/// types_json: JSON array of type strings
/// values_json: JSON array of value strings
/// out_buf: output buffer for encoded function data
/// buf_len: size of output buffer
/// Returns: number of bytes written, or negative error code
export fn primitives_abi_encode_function_data(
    signature: [*:0]const u8,
    types_json: [*:0]const u8,
    values_json: [*:0]const u8,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    const sig_str = std.mem.span(signature);
    const types_str = std.mem.span(types_json);
    const values_str = std.mem.span(values_json);

    const is_wasm = builtin.target.cpu.arch == .wasm32 or builtin.target.cpu.arch == .wasm64;
    var stack_buf: [if (is_wasm) 2 * 1024 * 1024 else 8192]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
    const allocator = fba.allocator();

    // Compute selector
    const selector = primitives.Abi.computeSelector(sig_str);

    // Parse types and values
    var types_list = std.array_list.AlignedManaged(primitives.Abi.AbiType, null).init(allocator);
    defer types_list.deinit();
    if (!parseJsonTypeArray(allocator, types_str, &types_list)) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    var values_strs = std.array_list.AlignedManaged([]const u8, null).init(allocator);
    defer values_strs.deinit();
    if (!parseJsonStringValueArray(values_str, &values_strs)) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    if (types_list.items.len != values_strs.items.len) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    // Parse ABI values
    var abi_values = std.array_list.AlignedManaged(primitives.Abi.AbiValue, null).init(allocator);
    defer {
        for (abi_values.items) |*v| {
            freeAbiValue(allocator, v);
        }
        abi_values.deinit();
    }

    for (types_list.items, values_strs.items) |abi_type, value_str| {
        const abi_value = parseAbiValue(allocator, abi_type, value_str) catch {
            return PRIMITIVES_ERROR_INVALID_INPUT;
        };
        abi_values.append(abi_value) catch {
            return PRIMITIVES_ERROR_OUT_OF_MEMORY;
        };
    }

    // Encode
    const encoded = primitives.Abi.encodeFunctionData(allocator, selector, abi_values.items) catch |err| {
        return switch (err) {
            error.OutOfMemory => PRIMITIVES_ERROR_OUT_OF_MEMORY,
            error.MaxLengthExceeded => PRIMITIVES_ERROR_MAX_LENGTH_EXCEEDED,
            else => PRIMITIVES_ERROR_INVALID_INPUT,
        };
    };
    defer allocator.free(encoded);

    if (encoded.len > buf_len) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_buf[0..encoded.len], encoded);
    return @intCast(encoded.len);
}

/// Decode function data (extract selector and decode parameters)
/// data: encoded function data (selector + parameters)
/// data_len: length of encoded data
/// types_json: JSON array of expected parameter types
/// out_selector: output buffer for 4-byte selector
/// out_buf: output buffer for JSON-encoded parameter values
/// buf_len: size of output buffer
/// Returns: number of bytes written to out_buf, or negative error code
export fn primitives_abi_decode_function_data(
    data: [*]const u8,
    data_len: usize,
    types_json: [*:0]const u8,
    out_selector: *[4]u8,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    const data_slice = data[0..data_len];
    const types_str = std.mem.span(types_json);

    const is_wasm = builtin.target.cpu.arch == .wasm32 or builtin.target.cpu.arch == .wasm64;
    var stack_buf: [if (is_wasm) 2 * 1024 * 1024 else 8192]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
    const allocator = fba.allocator();

    // Parse types
    var types_list = std.array_list.AlignedManaged(primitives.Abi.AbiType, null).init(allocator);
    defer types_list.deinit();
    if (!parseJsonTypeArray(allocator, types_str, &types_list)) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    // Decode
    const result = primitives.Abi.decodeFunctionData(allocator, data_slice, types_list.items) catch |err| {
        return switch (err) {
            error.OutOfMemory => PRIMITIVES_ERROR_OUT_OF_MEMORY,
            error.InvalidSelector, error.InvalidData => PRIMITIVES_ERROR_INVALID_INPUT,
            error.DataTooSmall, error.ZeroData => PRIMITIVES_ERROR_INVALID_LENGTH,
            else => PRIMITIVES_ERROR_INVALID_INPUT,
        };
    };
    defer {
        for (result.parameters) |*v| {
            freeAbiValue(allocator, v);
        }
        allocator.free(result.parameters);
    }

    // Copy selector
    @memcpy(out_selector, &result.selector);

    // Convert decoded values to JSON
    const json_result = formatAbiValuesToJson(allocator, result.parameters) catch {
        return PRIMITIVES_ERROR_OUT_OF_MEMORY;
    };
    defer allocator.free(json_result);

    if (json_result.len > buf_len) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_buf[0..json_result.len], json_result);
    return @intCast(json_result.len);
}

/// Encode packed (non-standard compact encoding)
/// types_json: JSON array of type strings
/// values_json: JSON array of value strings
/// out_buf: output buffer for packed encoding
/// buf_len: size of output buffer
/// Returns: number of bytes written, or negative error code
export fn primitives_abi_encode_packed(
    types_json: [*:0]const u8,
    values_json: [*:0]const u8,
    out_buf: [*]u8,
    buf_len: usize,
) c_int {
    const types_str = std.mem.span(types_json);
    const values_str = std.mem.span(values_json);

    const is_wasm = builtin.target.cpu.arch == .wasm32 or builtin.target.cpu.arch == .wasm64;
    var stack_buf: [if (is_wasm) 2 * 1024 * 1024 else 8192]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
    const allocator = fba.allocator();

    // Parse types
    var types_list = std.array_list.AlignedManaged(primitives.Abi.AbiType, null).init(allocator);
    defer types_list.deinit();
    if (!parseJsonTypeArray(allocator, types_str, &types_list)) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    // Parse values
    var values_strs = std.array_list.AlignedManaged([]const u8, null).init(allocator);
    defer values_strs.deinit();
    if (!parseJsonStringValueArray(values_str, &values_strs)) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    if (types_list.items.len != values_strs.items.len) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    // Parse ABI values
    var abi_values = std.array_list.AlignedManaged(primitives.Abi.AbiValue, null).init(allocator);
    defer {
        for (abi_values.items) |*v| {
            freeAbiValue(allocator, v);
        }
        abi_values.deinit();
    }

    for (types_list.items, values_strs.items) |abi_type, value_str| {
        const abi_value = parseAbiValue(allocator, abi_type, value_str) catch {
            return PRIMITIVES_ERROR_INVALID_INPUT;
        };
        abi_values.append(abi_value) catch {
            return PRIMITIVES_ERROR_OUT_OF_MEMORY;
        };
    }

    // Encode packed
    const encoded = primitives.Abi.encodePacked(allocator, abi_values.items) catch |err| {
        return switch (err) {
            error.OutOfMemory => PRIMITIVES_ERROR_OUT_OF_MEMORY,
        };
    };
    defer allocator.free(encoded);

    if (encoded.len > buf_len) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_buf[0..encoded.len], encoded);
    return @intCast(encoded.len);
}

/// Estimate gas cost for calldata
/// data: calldata bytes
/// data_len: length of calldata
/// Returns: estimated gas cost (u64), or negative error code
export fn primitives_abi_estimate_gas(
    data: [*]const u8,
    data_len: usize,
) c_longlong {
    const data_slice = data[0..data_len];
    const gas = primitives.Abi.estimateGasForData(data_slice);
    return @intCast(gas);
}

// ============================================================================
// Blob Operations (EIP-4844)
// ============================================================================

/// Encode data as a field-element-safe blob (same layout as
/// `Blob.encodeBlobData` and voltaire-ts `Blob.fromData`): byte 0 of every
/// 32-byte field element is 0x00, the usable stream starts with a 4-byte
/// big-endian length prefix, and at most `MAX_DATA_PER_BLOB` (126972) bytes fit.
/// out_blob must hold BYTES_PER_BLOB (131072) bytes.
/// Returns PRIMITIVES_SUCCESS on success
export fn primitives_blob_from_data(
    data: [*]const u8,
    data_len: usize,
    out_blob: [*]u8,
) c_int {
    const blob_module = @import("primitives").Blob;

    if (data_len > blob_module.MAX_DATA_PER_BLOB) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    const blob = blob_module.encodeBlobData(std.heap.page_allocator, data[0..data_len]) catch {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    };
    @memcpy(out_blob[0..blob_module.BYTES_PER_BLOB], &blob);
    return PRIMITIVES_SUCCESS;
}

/// Decode a blob written by `primitives_blob_from_data` / `Blob.encodeBlobData`.
/// blob must hold BYTES_PER_BLOB bytes; out_data must hold MAX_DATA_PER_BLOB
/// (126972) bytes. Writes the data length to out_len.
/// Returns PRIMITIVES_SUCCESS or a negative error code
export fn primitives_blob_to_data(
    blob: [*]const u8,
    out_data: [*]u8,
    out_len: *usize,
) c_int {
    const blob_module = @import("primitives").Blob;

    // decodeBlobData allocates exactly the declared length (<= MAX_DATA_PER_BLOB);
    // a fixed buffer over out_data keeps the result in caller memory, no heap use.
    var fba = std.heap.FixedBufferAllocator.init(out_data[0..blob_module.MAX_DATA_PER_BLOB]);
    const decoded = blob_module.decodeBlobData(fba.allocator(), blob[0..blob_module.BYTES_PER_BLOB].*) catch {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    };
    // FixedBufferAllocator places it at offset 0; the copy is a no-op then, and
    // keeps the contract independent of allocator layout (e.g. zero-length).
    std.mem.copyForwards(u8, out_data[0..decoded.len], decoded);
    out_len.* = decoded.len;

    return PRIMITIVES_SUCCESS;
}

/// Validate blob size
/// Returns 1 if valid, 0 if invalid
export fn primitives_blob_is_valid(
    blob_len: usize,
) c_int {
    const blob_module = @import("primitives").Blob;
    return if (blob_len == blob_module.BYTES_PER_BLOB) 1 else 0;
}

/// Calculate blob gas for number of blobs
/// Returns total blob gas
export fn primitives_blob_calculate_gas(
    blob_count: u32,
) u64 {
    const blob_module = @import("primitives").Blob;
    return @as(u64, blob_count) * blob_module.BLOB_GAS_PER_BLOB;
}

/// Estimate number of blobs needed for data size
/// Returns number of blobs required
export fn primitives_blob_estimate_count(
    data_size: usize,
) u32 {
    const blob_module = @import("primitives").Blob;
    if (data_size == 0) return 0;
    // Overflow-free ceiling division; saturate only after dividing so large
    // sizes on 32-bit targets (e.g. 4_294_967_295 -> 33_827) stay exact.
    const count = (data_size - 1) / blob_module.MAX_DATA_PER_BLOB + 1;
    return std.math.cast(u32, count) orelse std.math.maxInt(u32);
}

/// Calculate blob gas price from excess blob gas
/// Returns blob gas price
export fn primitives_blob_calculate_gas_price(
    excess_blob_gas: u64,
) u64 {
    const blob_module = @import("primitives").Blob;
    return blob_module.calculateBlobGasPrice(excess_blob_gas);
}

/// Calculate excess blob gas for next block
/// Returns excess blob gas
export fn primitives_blob_calculate_excess_gas(
    parent_excess: u64,
    parent_used: u64,
) u64 {
    const blob_module = @import("primitives").Blob;
    return blob_module.calculateExcessBlobGas(parent_excess, parent_used);
}

// ============================================================================
// Event Log Operations
// ============================================================================

/// Check if event log matches address filter
/// Returns 1 if matches, 0 if not
export fn primitives_eventlog_matches_address(
    log_address: *const [20]u8,
    filter_addresses: [*]const [20]u8,
    filter_count: usize,
) c_int {
    if (filter_count == 0) {
        return 1; // No filter means match all
    }

    for (0..filter_count) |i| {
        const filter_addr = filter_addresses[i];
        if (std.mem.eql(u8, log_address, &filter_addr)) {
            return 1;
        }
    }

    return 0;
}

/// Check if event log matches single topic filter
/// null_topic: 1 if topic filter is null (match any), 0 otherwise
/// Returns 1 if matches, 0 if not
export fn primitives_eventlog_matches_topic(
    log_topic: *const [32]u8,
    filter_topic: *const [32]u8,
    null_topic: c_int,
) c_int {
    if (null_topic != 0) {
        return 1; // Null filter matches any
    }

    return if (std.mem.eql(u8, log_topic, filter_topic)) 1 else 0;
}

/// Check if log matches topic array filter
/// Returns 1 if matches, 0 if not
export fn primitives_eventlog_matches_topics(
    log_topics: [*]const [32]u8,
    log_topic_count: usize,
    filter_topics: [*]const [32]u8,
    filter_nulls: [*]const c_int,
    filter_count: usize,
) c_int {
    for (0..filter_count) |i| {
        if (filter_nulls[i] != 0) {
            continue; // Null filter matches any
        }

        if (i >= log_topic_count) {
            return 0; // Log doesn't have enough topics
        }

        const log_topic = log_topics[i];
        const filter_topic = filter_topics[i];

        if (!std.mem.eql(u8, &log_topic, &filter_topic)) {
            return 0;
        }
    }

    return 1;
}

// ============================================================================
// Version info
// ============================================================================

export fn primitives_version_string() [*:0]const u8 {
    return "primitives-0.1.0";
}

// ============================================================================
// Access List API (EIP-2930)
// ============================================================================

/// Calculate gas cost for access list
/// entries: array of access list entries
/// entries_len: number of entries
/// out_cost: output for total gas cost
export fn primitives_access_list_gas_cost(
    entries: [*]const PrimitivesAccessListEntry,
    entries_len: usize,
    out_cost: *u64,
) c_int {
    const AccessList = primitives.AccessList;

    var total_cost: u64 = 0;
    const entries_slice = entries[0..entries_len];

    for (entries_slice) |entry| {
        // Gas cost per address
        total_cost += AccessList.ACCESS_LIST_ADDRESS_COST;

        // Gas cost per storage key
        total_cost += @as(u64, @intCast(entry.storage_keys_len)) * AccessList.ACCESS_LIST_STORAGE_KEY_COST;
    }

    out_cost.* = total_cost;
    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// Access List API (EIP-2930) - Structures
// ============================================================================

/// C-compatible Access List Entry structure
pub const PrimitivesAccessListEntry = extern struct {
    address: PrimitivesAddress,
    storage_keys_ptr: [*]const PrimitivesHash,
    storage_keys_len: usize,
};

// ============================================================================
// Authorization API (EIP-7702)
// ============================================================================

/// C-compatible Authorization structure
pub const PrimitivesAuthorization = extern struct {
    chain_id: u64,
    address: PrimitivesAddress,
    nonce: u64,
    v: u64,
    r: [32]u8,
    s: [32]u8,
};

/// Validate authorization structure
export fn primitives_authorization_validate(
    auth_ptr: *const PrimitivesAuthorization,
) c_int {
    const auth_module = @import("primitives").Authorization;
    const auth = auth_module.Authorization{
        .chain_id = auth_ptr.chain_id,
        .address = primitives.Address{ .bytes = auth_ptr.address.bytes },
        .nonce = auth_ptr.nonce,
        .v = auth_ptr.v,
        .r = auth_ptr.r,
        .s = auth_ptr.s,
    };

    auth.validate() catch {
        return PRIMITIVES_ERROR_AUTHORIZATION_INVALID;
    };

    return PRIMITIVES_SUCCESS;
}

/// Calculate authorization signing hash
export fn primitives_authorization_signing_hash(
    chain_id: u64,
    address_ptr: *const PrimitivesAddress,
    nonce: u64,
    out_hash: *PrimitivesHash,
) c_int {
    const auth_module = @import("primitives").Authorization;
    const auth = auth_module.Authorization{
        .chain_id = chain_id,
        .address = primitives.Address{ .bytes = address_ptr.bytes },
        .nonce = nonce,
        .v = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const hash = auth.signingHash() catch {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    };

    @memcpy(&out_hash.bytes, &hash);
    return PRIMITIVES_SUCCESS;
}

/// Recover authority (signer) from authorization
export fn primitives_authorization_authority(
    auth_ptr: *const PrimitivesAuthorization,
    out_address: *PrimitivesAddress,
) c_int {
    const auth_module = @import("primitives").Authorization;
    const auth = auth_module.Authorization{
        .chain_id = auth_ptr.chain_id,
        .address = primitives.Address{ .bytes = auth_ptr.address.bytes },
        .nonce = auth_ptr.nonce,
        .v = auth_ptr.v,
        .r = auth_ptr.r,
        .s = auth_ptr.s,
    };

    const authority = auth.authority() catch {
        return PRIMITIVES_ERROR_INVALID_SIGNATURE;
    };

    @memcpy(&out_address.bytes, &authority.bytes);
    return PRIMITIVES_SUCCESS;
}

/// Calculate gas cost for authorization list
export fn primitives_authorization_gas_cost(
    count: usize,
    empty_accounts: usize,
) u64 {
    const auth_module = @import("primitives").Authorization;
    return auth_module.calculateAuthorizationGasCost(&[_]auth_module.Authorization{}, empty_accounts) + (auth_module.PER_AUTH_BASE_COST * count);
}

// ============================================================================
// ============================================================================
// AES-GCM API
// ============================================================================

/// Encrypt with AES-128-GCM
export fn aesGcm128Encrypt(
    plaintext_ptr: [*]const u8,
    plaintext_len: usize,
    key_ptr: [*]const u8,
    nonce_ptr: [*]const u8,
    ad_ptr: [*]const u8,
    ad_len: usize,
    out_ptr: [*]u8,
) c_int {
    const plaintext = plaintext_ptr[0..plaintext_len];
    const key = key_ptr[0..16];
    const nonce = nonce_ptr[0..12];
    const additional_data = ad_ptr[0..ad_len];
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const ciphertext = crypto.aes_gcm.encrypt128(allocator, plaintext, key, nonce, additional_data) catch return 1;
    defer allocator.free(ciphertext);

    @memcpy(out_ptr[0..ciphertext.len], ciphertext);
    return 0;
}

/// Decrypt with AES-128-GCM
export fn aesGcm128Decrypt(
    ciphertext_ptr: [*]const u8,
    ciphertext_len: usize,
    key_ptr: [*]const u8,
    nonce_ptr: [*]const u8,
    ad_ptr: [*]const u8,
    ad_len: usize,
    out_ptr: [*]u8,
) c_int {
    const ciphertext = ciphertext_ptr[0..ciphertext_len];
    const key = key_ptr[0..16];
    const nonce = nonce_ptr[0..12];
    const additional_data = ad_ptr[0..ad_len];
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const plaintext = crypto.aes_gcm.decrypt128(allocator, ciphertext, key, nonce, additional_data) catch return 1;
    defer allocator.free(plaintext);

    @memcpy(out_ptr[0..plaintext.len], plaintext);
    return 0;
}

/// Encrypt with AES-256-GCM
export fn aesGcm256Encrypt(
    plaintext_ptr: [*]const u8,
    plaintext_len: usize,
    key_ptr: [*]const u8,
    nonce_ptr: [*]const u8,
    ad_ptr: [*]const u8,
    ad_len: usize,
    out_ptr: [*]u8,
) c_int {
    const plaintext = plaintext_ptr[0..plaintext_len];
    const key = key_ptr[0..32];
    const nonce = nonce_ptr[0..12];
    const additional_data = ad_ptr[0..ad_len];
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const ciphertext = crypto.aes_gcm.encrypt256(allocator, plaintext, key, nonce, additional_data) catch return 1;
    defer allocator.free(ciphertext);

    @memcpy(out_ptr[0..ciphertext.len], ciphertext);
    return 0;
}

/// Decrypt with AES-256-GCM
export fn aesGcm256Decrypt(
    ciphertext_ptr: [*]const u8,
    ciphertext_len: usize,
    key_ptr: [*]const u8,
    nonce_ptr: [*]const u8,
    ad_ptr: [*]const u8,
    ad_len: usize,
    out_ptr: [*]u8,
) c_int {
    const ciphertext = ciphertext_ptr[0..ciphertext_len];
    const key = key_ptr[0..32];
    const nonce = nonce_ptr[0..12];
    const additional_data = ad_ptr[0..ad_len];
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const plaintext = crypto.aes_gcm.decrypt256(allocator, ciphertext, key, nonce, additional_data) catch return 1;
    defer allocator.free(plaintext);

    @memcpy(out_ptr[0..plaintext.len], plaintext);
    return 0;
}

// ============================================================================
// X25519 API
// ============================================================================

/// Derive X25519 public key from secret key
export fn x25519DerivePublicKey(
    secret_ptr: [*]const u8,
    pub_ptr: [*]u8,
) c_int {
    const secret = secret_ptr[0..32];
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const public_key = crypto.x25519.publicKeyFromSecret(allocator, secret) catch return 1;
    defer allocator.free(public_key);

    @memcpy(pub_ptr[0..32], public_key);
    return 0;
}

/// Perform X25519 scalar multiplication (ECDH)
export fn x25519Scalarmult(
    secret_ptr: [*]const u8,
    pub_ptr: [*]const u8,
    shared_ptr: [*]u8,
) c_int {
    const secret = secret_ptr[0..32];
    const public_key = pub_ptr[0..32];
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const shared = crypto.x25519.scalarmult(allocator, secret, public_key) catch return 1;
    defer allocator.free(shared);

    @memcpy(shared_ptr[0..32], shared);
    return 0;
}

/// Generate X25519 keypair from seed
export fn x25519KeypairFromSeed(
    seed_ptr: [*]const u8,
    secret_ptr: [*]u8,
    pub_ptr: [*]u8,
) c_int {
    const seed = seed_ptr[0..32];

    const keypair = crypto.x25519.keypairFromSeed(seed) catch return 1;

    @memcpy(secret_ptr[0..32], &keypair.secret_key);
    @memcpy(pub_ptr[0..32], &keypair.public_key);
    return 0;
}

// ============================================================================
// Ed25519 API
// ============================================================================

/// Sign a message with Ed25519
/// message: message to sign
/// message_len: length of message
/// secret_key: 64-byte secret key
/// out_signature: 64-byte output buffer for signature
/// Returns 0 on success, negative error code on failure
export fn ed25519Sign(
    message: [*]const u8,
    message_len: usize,
    secret_key: [*]const u8,
    out_signature: [*]u8,
) c_int {
    const msg = message[0..message_len];
    const sk = secret_key[0..64];

    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const signature = crypto.ed25519.sign(allocator, msg, sk) catch {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    };
    defer allocator.free(signature);

    if (signature.len != 64) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_signature[0..64], signature);
    return 0;
}

/// Verify an Ed25519 signature
/// message: message that was signed
/// message_len: length of message
/// signature: 64-byte signature
/// public_key: 32-byte public key
/// Returns 0 if valid, 1 if invalid, negative on error
export fn ed25519Verify(
    message: [*]const u8,
    message_len: usize,
    signature: [*]const u8,
    public_key: [*]const u8,
) c_int {
    const msg = message[0..message_len];
    const sig = signature[0..64];
    const pk = public_key[0..32];

    const valid = crypto.ed25519.verify(sig, msg, pk) catch {
        return PRIMITIVES_ERROR_INVALID_SIGNATURE;
    };

    return if (valid) 0 else 1;
}

/// Derive Ed25519 public key from secret key
/// secret_key: 64-byte secret key
/// out_public_key: 32-byte output buffer for public key
/// Returns 0 on success, negative error code on failure
export fn ed25519DerivePublicKey(
    secret_key: [*]const u8,
    out_public_key: [*]u8,
) c_int {
    const sk = secret_key[0..64];

    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const public_key = crypto.ed25519.publicKeyFromSecret(allocator, sk) catch {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    };
    defer allocator.free(public_key);

    if (public_key.len != 32) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_public_key[0..32], public_key);
    return 0;
}

// ============================================================================
// P256 (secp256r1) API
// ============================================================================

/// Sign a hash with P256
/// hash: 32-byte hash to sign
/// private_key: 32-byte private key
/// out_signature: 64-byte output buffer for signature (r || s)
/// Returns 0 on success, negative error code on failure
export fn p256Sign(
    hash: [*]const u8,
    private_key: [*]const u8,
    out_signature: [*]u8,
) c_int {
    const h = hash[0..32];
    const pk = private_key[0..32];

    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const signature = crypto.p256.sign(allocator, h, pk) catch {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    };
    defer allocator.free(signature);

    if (signature.len != 64) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_signature[0..64], signature);
    return 0;
}

/// Verify a P256 signature
/// hash: 32-byte hash that was signed
/// signature: 64-byte signature (r || s)
/// public_key: 64-byte uncompressed public key (x || y)
/// Returns 0 if valid, 1 if invalid, negative on error
export fn p256Verify(
    hash: [*]const u8,
    signature: [*]const u8,
    public_key: [*]const u8,
) c_int {
    const h = hash[0..32];
    const sig = signature[0..64];
    const pk = public_key[0..64];

    const r = sig[0..32];
    const s = sig[32..64];

    const valid = crypto.p256.verify(h, r, s, pk) catch {
        return PRIMITIVES_ERROR_INVALID_SIGNATURE;
    };

    return if (valid) 0 else 1;
}

/// Derive P256 public key from private key
/// private_key: 32-byte private key
/// out_public_key: 64-byte output buffer for uncompressed public key (x || y)
/// Returns 0 on success, negative error code on failure
export fn p256DerivePublicKey(
    private_key: [*]const u8,
    out_public_key: [*]u8,
) c_int {
    const pk = private_key[0..32];

    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const public_key = crypto.p256.publicKeyFromPrivate(allocator, pk) catch {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    };
    defer allocator.free(public_key);

    if (public_key.len != 64) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_public_key[0..64], public_key);
    return 0;
}

/// Perform P256 ECDH key exchange
/// private_key: 32-byte private key
/// public_key: 64-byte uncompressed public key (x || y)
/// out_shared: 32-byte output buffer for shared secret
/// Returns 0 on success, negative error code on failure
export fn p256Ecdh(
    private_key: [*]const u8,
    public_key: [*]const u8,
    out_shared: [*]u8,
) c_int {
    const pk = private_key[0..32];
    const pubkey = public_key[0..64];

    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const shared = crypto.p256.ecdh(allocator, pk, pubkey) catch {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    };
    defer allocator.free(shared);

    if (shared.len != 32) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_shared[0..32], shared);
    return 0;
}

// ============================================================================
// HD Wallet (BIP-39 / BIP-32) API - libwally-core bindings
// ============================================================================

// External libwally-core declarations
// Stub libwally functions for WASM (libwally not available in WASM)
const is_wasm_target = builtin.target.cpu.arch == .wasm32 or builtin.target.cpu.arch == .wasm64;

const bip39_mnemonic_from_bytes = if (is_wasm_target)
    struct {
        fn stub(_: ?*const anyopaque, _: [*]const u8, _: usize, _: *[*:0]u8) c_int {
            return -1;
        }
    }.stub
else
    struct {
        extern fn bip39_mnemonic_from_bytes(w: ?*const anyopaque, bytes: [*]const u8, bytes_len: usize, output: *[*:0]u8) c_int;
    }.bip39_mnemonic_from_bytes;

const bip39_mnemonic_to_seed512 = if (is_wasm_target)
    struct {
        fn stub(_: [*:0]const u8, _: ?[*:0]const u8, _: [*]u8, _: usize) c_int {
            return -1;
        }
    }.stub
else
    struct {
        extern fn bip39_mnemonic_to_seed512(mnemonic: [*:0]const u8, passphrase: ?[*:0]const u8, bytes_out: [*]u8, len: usize) c_int;
    }.bip39_mnemonic_to_seed512;

const bip39_mnemonic_validate = if (is_wasm_target)
    struct {
        fn stub(_: ?*const anyopaque, _: [*:0]const u8) c_int {
            return -1;
        }
    }.stub
else
    struct {
        extern fn bip39_mnemonic_validate(w: ?*const anyopaque, mnemonic: [*:0]const u8) c_int;
    }.bip39_mnemonic_validate;

const bip32_key_from_seed_alloc = if (is_wasm_target)
    struct {
        fn stub(_: [*]const u8, _: usize, _: u32, _: u32, _: *?*anyopaque) c_int {
            return -1;
        }
    }.stub
else
    struct {
        extern fn bip32_key_from_seed_alloc(bytes: [*]const u8, bytes_len: usize, version: u32, flags: u32, output: *?*anyopaque) c_int;
    }.bip32_key_from_seed_alloc;

const bip32_key_from_parent_path_alloc = if (is_wasm_target)
    struct {
        fn stub(_: *const anyopaque, _: [*]const u32, _: usize, _: u32, _: *?*anyopaque) c_int {
            return -1;
        }
    }.stub
else
    struct {
        extern fn bip32_key_from_parent_path_alloc(hdkey: *const anyopaque, child_path: [*]const u32, child_path_len: usize, flags: u32, output: *?*anyopaque) c_int;
    }.bip32_key_from_parent_path_alloc;

const bip32_key_free = if (is_wasm_target)
    struct {
        fn stub(_: *const anyopaque) c_int {
            return -1;
        }
    }.stub
else
    struct {
        extern fn bip32_key_free(hdkey: *const anyopaque) c_int;
    }.bip32_key_free;

const wally_free_string = if (is_wasm_target)
    struct {
        fn stub(_: [*:0]const u8) void {}
    }.stub
else
    struct {
        extern fn wally_free_string(str: [*:0]const u8) void;
    }.wally_free_string;

// BIP32 constants
const BIP32_VER_MAIN_PRIVATE: u32 = 0x0488ADE4;
const BIP32_FLAG_KEY_PRIVATE: u32 = 0x0;
const BIP39_SEED_LEN_512: usize = 64;

// HD Key structure matching libwally ext_key
const ExtKey = extern struct {
    chain_code: [32]u8,
    parent160: [20]u8,
    depth: u8,
    pad1: [10]u8,
    priv_key: [33]u8,
    child_num: u32,
    hash160: [20]u8,
    version: u32,
    pad2: [3]u8,
    pub_key: [33]u8,
};

/// Generate BIP-39 mnemonic from entropy
/// entropy_len: 16 (128 bits) or 32 (256 bits)
/// out_mnemonic: must be large enough (at least 256 bytes)
/// Returns length of mnemonic string or negative error code
export fn hdwallet_generate_mnemonic(
    entropy: [*]const u8,
    entropy_len: usize,
    out_mnemonic: [*]u8,
    out_len: usize,
) c_int {
    if (entropy_len != 16 and entropy_len != 32) {
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    var mnemonic_ptr: [*:0]u8 = undefined;
    const result = bip39_mnemonic_from_bytes(null, entropy, entropy_len, &mnemonic_ptr);

    if (result != 0) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    const mnemonic_cstr = std.mem.span(mnemonic_ptr);
    if (mnemonic_cstr.len >= out_len) {
        wally_free_string(mnemonic_ptr);
        return PRIMITIVES_ERROR_INVALID_LENGTH;
    }

    @memcpy(out_mnemonic[0..mnemonic_cstr.len], mnemonic_cstr);
    out_mnemonic[mnemonic_cstr.len] = 0; // null terminator

    wally_free_string(mnemonic_ptr);
    return @intCast(mnemonic_cstr.len);
}

/// Convert BIP-39 mnemonic to seed (512 bits)
/// passphrase: optional, pass NULL if not needed
export fn hdwallet_mnemonic_to_seed(
    mnemonic: [*:0]const u8,
    passphrase: ?[*:0]const u8,
    out_seed: *[64]u8,
) c_int {
    const result = bip39_mnemonic_to_seed512(mnemonic, passphrase, out_seed, BIP39_SEED_LEN_512);

    if (result != 0) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    return PRIMITIVES_SUCCESS;
}

/// Validate BIP-39 mnemonic checksum
/// Returns 1 if valid, 0 if invalid
export fn hdwallet_validate_mnemonic(
    mnemonic: [*:0]const u8,
) c_int {
    const result = bip39_mnemonic_validate(null, mnemonic);
    return if (result == 0) 1 else 0;
}

/// Create HD root key from seed
/// Returns opaque handle to HD key or 0 on error
export fn hdwallet_from_seed(
    seed: [*]const u8,
    seed_len: usize,
) usize {
    if (seed_len != BIP39_SEED_LEN_512) {
        return 0;
    }

    var hdkey: ?*anyopaque = null;
    const result = bip32_key_from_seed_alloc(
        seed,
        seed_len,
        BIP32_VER_MAIN_PRIVATE,
        0,
        &hdkey,
    );

    if (result != 0 or hdkey == null) {
        return 0;
    }

    return @intFromPtr(hdkey);
}

/// Derive child key from path
/// path: array of u32 child indices (use 0x80000000 + index for hardened)
/// Returns opaque handle to derived HD key or 0 on error
export fn hdwallet_derive(
    hdkey_handle: usize,
    path: [*]const u32,
    path_len: usize,
) usize {
    if (hdkey_handle == 0) {
        return 0;
    }

    const hdkey = @as(*const anyopaque, @ptrFromInt(hdkey_handle));
    var child_key: ?*anyopaque = null;

    const result = bip32_key_from_parent_path_alloc(
        hdkey,
        path,
        path_len,
        BIP32_FLAG_KEY_PRIVATE,
        &child_key,
    );

    if (result != 0 or child_key == null) {
        return 0;
    }

    return @intFromPtr(child_key);
}

/// Get private key from HD key
export fn hdwallet_get_private_key(
    hdkey_handle: usize,
    out_private_key: *[32]u8,
) c_int {
    if (hdkey_handle == 0) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    const hdkey = @as(*const ExtKey, @ptrFromInt(hdkey_handle));

    // Private key is stored with prefix byte 0, skip it
    @memcpy(out_private_key, hdkey.priv_key[1..33]);

    return PRIMITIVES_SUCCESS;
}

/// Get public key from HD key
export fn hdwallet_get_public_key(
    hdkey_handle: usize,
    out_public_key: *[33]u8,
) c_int {
    if (hdkey_handle == 0) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    const hdkey = @as(*const ExtKey, @ptrFromInt(hdkey_handle));
    @memcpy(out_public_key, &hdkey.pub_key);

    return PRIMITIVES_SUCCESS;
}

/// Get Ethereum address from HD key
export fn hdwallet_get_address(
    hdkey_handle: usize,
    out_address: *PrimitivesAddress,
) c_int {
    if (is_wasm_target) {
        return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    }
    if (hdkey_handle == 0) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }

    const hdkey = @as(*const ExtKey, @ptrFromInt(hdkey_handle));

    // Public key is compressed (33 bytes), decompress to get x,y (skip prefix byte)
    const x = std.mem.readInt(u256, hdkey.pub_key[1..33], .big);

    // Reconstruct full public key y coordinate from x
    // For now, use secp256k1 point decompression
    const prefix = hdkey.pub_key[0];
    const is_odd = prefix == 0x03;

    // Calculate y^2 = x^3 + 7 (secp256k1 curve equation)
    const p = crypto.secp256k1.SECP256K1_P;
    const x3 = crypto.secp256k1.unauditedMulmod(
        crypto.secp256k1.unauditedMulmod(x, x, p),
        x,
        p,
    );
    const y_squared = crypto.secp256k1.unauditedAddmod(x3, 7, p);

    // Compute square root
    const y = crypto.secp256k1.unauditedSqrt(y_squared, p) orelse {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    };

    // Select correct y based on parity
    const y_final = if ((y & 1) == @intFromBool(is_odd)) y else p - y;

    // Hash public key (x || y) with keccak256
    var pub_key_bytes: [64]u8 = undefined;
    std.mem.writeInt(u256, pub_key_bytes[0..32], x, .big);
    std.mem.writeInt(u256, pub_key_bytes[32..64], y_final, .big);

    const hash = crypto.HashUtils.keccak256(&pub_key_bytes);

    // Address is last 20 bytes of hash
    @memcpy(&out_address.bytes, hash[12..32]);

    return PRIMITIVES_SUCCESS;
}

/// Free HD key
export fn hdwallet_free(
    hdkey_handle: usize,
) c_int {
    if (hdkey_handle == 0) {
        return PRIMITIVES_SUCCESS;
    }

    const hdkey = @as(*const anyopaque, @ptrFromInt(hdkey_handle));
    _ = bip32_key_free(hdkey);

    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// WASM Memory Management
// ============================================================================

// Note: For WASM, we use a simplified memory model where JavaScript manages
// the linear memory directly. The functions use stack-based allocators internally,
// so no explicit malloc/free exports are needed. JavaScript will allocate buffers
// in the linear memory and pass pointers to these functions.

// ============================================================================
// Bytecode Advanced Analysis API
// ============================================================================

/// Get next PC after current instruction
/// Returns next PC position or -1 if at end of bytecode
export fn primitives_bytecode_get_next_pc(
    code: [*]const u8,
    code_len: usize,
    current_pc: u32,
) i64 {
    const bytecode = code[0..code_len];

    if (current_pc >= bytecode.len) {
        return -1; // At end or beyond
    }

    const opcode = bytecode[current_pc];

    // PUSH1-PUSH32: skip immediate data
    if (opcode >= 0x60 and opcode <= 0x7f) {
        const push_size = opcode - 0x5f;
        const next_pc: u32 = current_pc + 1 + push_size;
        if (next_pc <= bytecode.len) {
            return next_pc;
        }
        return -1;
    }

    // Single-byte instruction
    const next_pc: u32 = current_pc + 1;
    if (next_pc <= bytecode.len) {
        return next_pc;
    }
    return -1;
}

/// Instruction data structure (for serialization)
const InstructionData = packed struct {
    pc: u32,
    opcode: u8,
    // For PUSH instructions: the immediate value length
    push_size: u8,
    _padding: u16 = 0,
};

/// Scan bytecode and collect all instructions in a range
/// Returns number of instructions found or negative error code
export fn primitives_bytecode_scan(
    code: [*]const u8,
    code_len: usize,
    start_pc: u32,
    end_pc: u32,
    out_instructions: [*]u8,
    out_len: *usize,
) c_int {
    const bytecode = code[0..code_len];

    if (start_pc > end_pc or start_pc >= bytecode.len) {
        out_len.* = 0;
        return 0;
    }

    var pc: u32 = start_pc;
    var count: usize = 0;
    const max_instructions = out_len.* / @sizeOf(InstructionData);

    while (pc < end_pc and pc < bytecode.len and count < max_instructions) {
        const opcode = bytecode[pc];
        const instruction = InstructionData{
            .pc = pc,
            .opcode = opcode,
            .push_size = if (opcode >= 0x60 and opcode <= 0x7f) opcode - 0x5f else 0,
        };

        // Write instruction to output buffer
        const offset = count * @sizeOf(InstructionData);
        const dest = out_instructions[offset .. offset + @sizeOf(InstructionData)];
        @memcpy(dest, std.mem.asBytes(&instruction));

        count += 1;

        // Move to next instruction
        if (opcode >= 0x60 and opcode <= 0x7f) {
            const push_size = opcode - 0x5f;
            pc += 1 + push_size;
        } else {
            pc += 1;
        }
    }

    out_len.* = count * @sizeOf(InstructionData);
    return @intCast(count);
}

/// Fusion pattern detection (simple: detect PUSH followed by operations)
const FusionPattern = packed struct {
    pc: u32,
    pattern_type: u8, // 1 = PUSH+<op>, 2 = DUP+<op>, etc.
    first_opcode: u8,
    second_opcode: u8,
};

/// Detect instruction fusion patterns (optimizable instruction sequences)
/// Returns number of fusion patterns found
export fn primitives_bytecode_detect_fusions(
    code: [*]const u8,
    code_len: usize,
    out_fusions: [*]u8,
    out_len: *usize,
) c_int {
    const bytecode = code[0..code_len];

    var pc: u32 = 0;
    var count: usize = 0;
    const max_fusions = out_len.* / @sizeOf(FusionPattern);

    while (pc + 1 < bytecode.len and count < max_fusions) {
        const opcode = bytecode[pc];

        // Skip PUSH immediates
        if (opcode >= 0x60 and opcode <= 0x7f) {
            const push_size = opcode - 0x5f;
            const next_pc = pc + 1 + push_size;

            if (next_pc < bytecode.len) {
                const next_opcode = bytecode[next_pc];

                // Detect PUSH+<binary op> fusion patterns
                // Common patterns: PUSH+ADD, PUSH+SUB, PUSH+MUL, etc.
                if ((next_opcode >= 0x01 and next_opcode <= 0x0c) or // arithmetic
                    (next_opcode >= 0x10 and next_opcode <= 0x1a))
                {
                    // comparison/bitwise
                    const fusion = FusionPattern{
                        .pc = pc,
                        .pattern_type = 1, // PUSH+OP
                        .first_opcode = opcode,
                        .second_opcode = next_opcode,
                    };

                    const offset = count * @sizeOf(FusionPattern);
                    const dest = out_fusions[offset .. offset + @sizeOf(FusionPattern)];
                    @memcpy(dest, std.mem.asBytes(&fusion));
                    count += 1;
                }
            }

            pc = next_pc;
        } else if (opcode >= 0x80 and opcode <= 0x8f) {
            // DUP1-DUP16: check for DUP+<op> fusions
            if (pc + 1 < bytecode.len) {
                const next_opcode = bytecode[pc + 1];

                if ((next_opcode >= 0x01 and next_opcode <= 0x0c) or (next_opcode >= 0x10 and next_opcode <= 0x1a)) {
                    const fusion = FusionPattern{
                        .pc = pc,
                        .pattern_type = 2, // DUP+OP
                        .first_opcode = opcode,
                        .second_opcode = next_opcode,
                    };

                    const offset = count * @sizeOf(FusionPattern);
                    const dest = out_fusions[offset .. offset + @sizeOf(FusionPattern)];
                    @memcpy(dest, std.mem.asBytes(&fusion));
                    count += 1;
                }
            }
            pc += 1;
        } else {
            pc += 1;
        }
    }

    out_len.* = count * @sizeOf(FusionPattern);
    return @intCast(count);
}

// ============================================================================
// KZG Commitments API (EIP-4844)
// ============================================================================

pub const PRIMITIVES_ERROR_KZG_NOT_LOADED: c_int = -20;
pub const PRIMITIVES_ERROR_KZG_INVALID_BLOB: c_int = -21;
pub const PRIMITIVES_ERROR_KZG_INVALID_PROOF: c_int = -22;

/// KZG Blob size (131072 bytes = 128KB)
pub const KZG_BLOB_SIZE: usize = 131072;
/// KZG Commitment size (48 bytes)
pub const KZG_COMMITMENT_SIZE: usize = 48;
/// KZG Proof size (48 bytes)
pub const KZG_PROOF_SIZE: usize = 48;

/// Load trusted setup from embedded data (native targets only).
/// On wasm32, returns PRIMITIVES_ERROR_KZG_NOT_LOADED because the 788 KB setup
/// is not embedded; call kzg_load_trusted_setup_bytes() instead.
/// Returns PRIMITIVES_SUCCESS on success
export fn kzg_load_trusted_setup() c_int {
    if (is_wasm_target) {
        return PRIMITIVES_ERROR_KZG_NOT_LOADED;
    }
    crypto.c_kzg.loadTrustedSetupFromText(crypto.c_kzg.embedded_trusted_setup, 0) catch {
        return PRIMITIVES_ERROR_KZG_NOT_LOADED;
    };
    return PRIMITIVES_SUCCESS;
}

/// Load KZG trusted setup from raw trusted_setup.txt bytes at runtime.
/// Supported on both wasm32 and native targets.
/// Returns PRIMITIVES_SUCCESS on success, or negative error code on failure.
export fn kzg_load_trusted_setup_bytes(
    data: [*]const u8,
    len: usize,
) c_int {
    if (@intFromPtr(data) == 0 or len == 0) {
        return PRIMITIVES_ERROR_INVALID_INPUT;
    }
    crypto.c_kzg.loadTrustedSetupFromText(data[0..len], 0) catch {
        return PRIMITIVES_ERROR_KZG_NOT_LOADED;
    };
    return PRIMITIVES_SUCCESS;
}

/// Free trusted setup
export fn kzg_free_trusted_setup() c_int {
    crypto.c_kzg.freeTrustedSetup() catch {
        return PRIMITIVES_ERROR_KZG_NOT_LOADED;
    };
    return PRIMITIVES_SUCCESS;
}

/// Map a KZG binding error to a C error code. A missing trusted setup is
/// reported as PRIMITIVES_ERROR_KZG_NOT_LOADED, never as an invalid blob or proof.
fn kzgErrorCode(err: crypto.c_kzg.KZGError, otherwise: c_int) c_int {
    return if (err == error.TrustedSetupNotLoaded) PRIMITIVES_ERROR_KZG_NOT_LOADED else otherwise;
}

/// Convert blob to KZG commitment
/// blob: pointer to 131072-byte blob
/// out_commitment: pointer to 48-byte output buffer
export fn kzg_blob_to_commitment(
    blob: [*]const u8,
    out_commitment: [*]u8,
) c_int {
    const blob_ptr: *const [KZG_BLOB_SIZE]u8 = @ptrCast(blob);
    const commitment = crypto.c_kzg.blobToKZGCommitment(blob_ptr) catch |err| {
        return kzgErrorCode(err, PRIMITIVES_ERROR_KZG_INVALID_BLOB);
    };
    @memcpy(out_commitment[0..KZG_COMMITMENT_SIZE], &commitment);
    return PRIMITIVES_SUCCESS;
}

/// Compute KZG proof at evaluation point z
/// blob: pointer to 131072-byte blob
/// z: pointer to 32-byte evaluation point
/// out_proof: pointer to 48-byte proof output
/// out_y: pointer to 32-byte y value output
export fn kzg_compute_proof(
    blob: [*]const u8,
    z: [*]const u8,
    out_proof: [*]u8,
    out_y: [*]u8,
) c_int {
    const blob_ptr: *const [KZG_BLOB_SIZE]u8 = @ptrCast(blob);
    const z_ptr: *const [32]u8 = @ptrCast(z);
    const result = crypto.c_kzg.computeKZGProof(blob_ptr, z_ptr) catch |err| {
        return kzgErrorCode(err, PRIMITIVES_ERROR_KZG_INVALID_BLOB);
    };
    @memcpy(out_proof[0..KZG_PROOF_SIZE], &result.proof);
    @memcpy(out_y[0..32], &result.y);
    return PRIMITIVES_SUCCESS;
}

/// Compute blob KZG proof
/// blob: pointer to 131072-byte blob
/// commitment: pointer to 48-byte commitment
/// out_proof: pointer to 48-byte proof output
export fn kzg_compute_blob_proof(
    blob: [*]const u8,
    commitment: [*]const u8,
    out_proof: [*]u8,
) c_int {
    const blob_ptr: *const [KZG_BLOB_SIZE]u8 = @ptrCast(blob);
    const commitment_ptr: *const [KZG_COMMITMENT_SIZE]u8 = @ptrCast(commitment);
    const proof = crypto.c_kzg.computeBlobKZGProof(blob_ptr, commitment_ptr) catch |err| {
        return kzgErrorCode(err, PRIMITIVES_ERROR_KZG_INVALID_BLOB);
    };
    @memcpy(out_proof[0..KZG_PROOF_SIZE], &proof);
    return PRIMITIVES_SUCCESS;
}

/// Verify KZG proof
/// commitment: pointer to 48-byte commitment
/// z: pointer to 32-byte evaluation point
/// y: pointer to 32-byte y value
/// proof: pointer to 48-byte proof
/// Returns 1 if valid, 0 if invalid, negative on error
export fn kzg_verify_proof(
    commitment: [*]const u8,
    z: [*]const u8,
    y: [*]const u8,
    proof: [*]const u8,
) c_int {
    const commitment_ptr: *const [KZG_COMMITMENT_SIZE]u8 = @ptrCast(commitment);
    const z_ptr: *const [32]u8 = @ptrCast(z);
    const y_ptr: *const [32]u8 = @ptrCast(y);
    const proof_ptr: *const [KZG_PROOF_SIZE]u8 = @ptrCast(proof);
    const valid = crypto.c_kzg.verifyKZGProof(commitment_ptr, z_ptr, y_ptr, proof_ptr) catch |err| {
        return kzgErrorCode(err, PRIMITIVES_ERROR_KZG_INVALID_PROOF);
    };
    return if (valid) 1 else 0;
}

/// Verify blob KZG proof
/// blob: pointer to 131072-byte blob
/// commitment: pointer to 48-byte commitment
/// proof: pointer to 48-byte proof
/// Returns 1 if valid, 0 if invalid, negative on error
export fn kzg_verify_blob_proof(
    blob: [*]const u8,
    commitment: [*]const u8,
    proof: [*]const u8,
) c_int {
    const blob_ptr: *const [KZG_BLOB_SIZE]u8 = @ptrCast(blob);
    const commitment_ptr: *const [KZG_COMMITMENT_SIZE]u8 = @ptrCast(commitment);
    const proof_ptr: *const [KZG_PROOF_SIZE]u8 = @ptrCast(proof);
    const valid = crypto.c_kzg.verifyBlobKZGProof(blob_ptr, commitment_ptr, proof_ptr) catch |err| {
        return kzgErrorCode(err, PRIMITIVES_ERROR_KZG_INVALID_PROOF);
    };
    return if (valid) 1 else 0;
}

// ============================================================================
// BN254 Elliptic Curve API (EIP-196 / EIP-197, Native Only)
// ============================================================================

/// BN254 G1 point addition (EIP-196 ECADD).
/// input: up to 128 bytes (right-padded with zeros if shorter, truncated if longer).
/// out_buf: output buffer of at least 64 bytes (x || y, big-endian).
/// Returns PRIMITIVES_SUCCESS on success, PRIMITIVES_ERROR_UNSUPPORTED_TYPE on WASM.
export fn primitives_bn254_ecadd(
    input: [*]const u8,
    input_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (out_len < 64) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (input_len > 0 and @intFromPtr(input) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;

    var padded = @as([128]u8, @splat(0));
    const copy_len = @min(input_len, 128);
    if (copy_len > 0) @memcpy(padded[0..copy_len], input[0..copy_len]);

    crypto.bn254.bn254Add(&padded, out_buf[0..64]) catch return PRIMITIVES_ERROR_INVALID_INPUT;
    return PRIMITIVES_SUCCESS;
}

/// BN254 G1 scalar multiplication (EIP-196 ECMUL).
/// input: up to 96 bytes (x || y || scalar, right-padded with zeros if shorter).
/// out_buf: output buffer of at least 64 bytes (x || y, big-endian).
/// Returns PRIMITIVES_SUCCESS on success, PRIMITIVES_ERROR_UNSUPPORTED_TYPE on WASM.
export fn primitives_bn254_ecmul(
    input: [*]const u8,
    input_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (out_len < 64) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (input_len > 0 and @intFromPtr(input) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;

    var padded = @as([96]u8, @splat(0));
    const copy_len = @min(input_len, 96);
    if (copy_len > 0) @memcpy(padded[0..copy_len], input[0..copy_len]);

    crypto.bn254.bn254Mul(&padded, out_buf[0..64]) catch return PRIMITIVES_ERROR_INVALID_INPUT;
    return PRIMITIVES_SUCCESS;
}

/// BN254 pairing check (EIP-197 ECPAIRING).
/// input: multiple of 192 bytes (G1 || G2 pairs). Empty input yields true.
/// out_buf: output buffer of at least 32 bytes (0x00..01 for true, 0x00..00 for false).
/// Returns PRIMITIVES_SUCCESS on success, PRIMITIVES_ERROR_UNSUPPORTED_TYPE on WASM.
export fn primitives_bn254_ecpairing(
    input: [*]const u8,
    input_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (out_len < 32) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (input_len % 192 != 0) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (input_len > 0 and @intFromPtr(input) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;

    const slice = if (input_len == 0) &[_]u8{} else input[0..input_len];
    const ok = crypto.bn254.bn254Pairing(slice) catch return PRIMITIVES_ERROR_INVALID_INPUT;
    @memset(out_buf[0..32], 0);
    if (ok) out_buf[31] = 1;
    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// Modular Exponentiation API (EIP-198, Native Only)
// ============================================================================

/// Big-integer modular exponentiation: base^exp mod modulus (big-endian bytes).
/// out_buf must be at least mod_len bytes. Returns PRIMITIVES_ERROR_INVALID_INPUT if modulus is zero.
/// Returns PRIMITIVES_SUCCESS on success, PRIMITIVES_ERROR_UNSUPPORTED_TYPE on WASM.
export fn primitives_modexp(
    base: [*]const u8,
    base_len: usize,
    exp: [*]const u8,
    exp_len: usize,
    modulus: [*]const u8,
    mod_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (mod_len == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    if (out_len < mod_len) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (base_len > 0 and @intFromPtr(base) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    if (exp_len > 0 and @intFromPtr(exp) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    if (@intFromPtr(modulus) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;

    const base_slice = if (base_len == 0) &[_]u8{} else base[0..base_len];
    const exp_slice = if (exp_len == 0) &[_]u8{} else exp[0..exp_len];
    const mod_slice = modulus[0..mod_len];

    const result = crypto.ModExp.modexp(std.heap.c_allocator, base_slice, exp_slice, mod_slice) catch |err| {
        return switch (err) {
            error.OutOfMemory, error.AllocationFailed => PRIMITIVES_ERROR_OUT_OF_MEMORY,
            else => PRIMITIVES_ERROR_INVALID_INPUT,
        };
    };
    defer std.heap.c_allocator.free(result);
    @memcpy(out_buf[0..result.len], result);
    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// BLS12-381 Elliptic Curve API (EIP-2537 via blst, Native Only)
// ============================================================================

fn blsErrorToCode(err: crypto.Crypto.bls12_381.Error) c_int {
    return switch (err) {
        error.InvalidInput => PRIMITIVES_ERROR_INVALID_LENGTH,
        else => PRIMITIVES_ERROR_INVALID_INPUT,
    };
}

/// BLS12-381 G1 point addition (EIP-2537 BLS12_G1ADD).
/// input: 256 bytes (two 128-byte G1 points). out_buf: >= 128 bytes.
export fn primitives_bls12_381_g1_add(
    input: [*]const u8,
    input_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (input_len != 256 or out_len < 128) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (@intFromPtr(input) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    crypto.Crypto.bls12_381.g1Add(input[0..input_len], out_buf[0..128]) catch |err| return blsErrorToCode(err);
    return PRIMITIVES_SUCCESS;
}

/// BLS12-381 G1 scalar multiplication (single-pair EIP-2537 G1MSM).
/// input: 160 bytes (128-byte G1 point || 32-byte scalar). out_buf: >= 128 bytes.
export fn primitives_bls12_381_g1_mul(
    input: [*]const u8,
    input_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (input_len != 160 or out_len < 128) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (@intFromPtr(input) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    crypto.Crypto.bls12_381.g1Mul(input[0..input_len], out_buf[0..128]) catch |err| return blsErrorToCode(err);
    return PRIMITIVES_SUCCESS;
}

/// BLS12-381 G1 multi-scalar multiplication (EIP-2537 BLS12_G1MSM).
/// input: 160 * k bytes (k >= 1). out_buf: >= 128 bytes.
export fn primitives_bls12_381_g1_msm(
    input: [*]const u8,
    input_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (input_len == 0 or input_len % 160 != 0 or out_len < 128) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (@intFromPtr(input) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    crypto.Crypto.bls12_381.g1Msm(input[0..input_len], out_buf[0..128]) catch |err| return blsErrorToCode(err);
    return PRIMITIVES_SUCCESS;
}

/// BLS12-381 G2 point addition (EIP-2537 BLS12_G2ADD).
/// input: 512 bytes (two 256-byte G2 points). out_buf: >= 256 bytes.
export fn primitives_bls12_381_g2_add(
    input: [*]const u8,
    input_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (input_len != 512 or out_len < 256) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (@intFromPtr(input) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    crypto.Crypto.bls12_381.g2Add(input[0..input_len], out_buf[0..256]) catch |err| return blsErrorToCode(err);
    return PRIMITIVES_SUCCESS;
}

/// BLS12-381 G2 scalar multiplication (single-pair EIP-2537 G2MSM).
/// input: 288 bytes (256-byte G2 point || 32-byte scalar). out_buf: >= 256 bytes.
export fn primitives_bls12_381_g2_mul(
    input: [*]const u8,
    input_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (input_len != 288 or out_len < 256) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (@intFromPtr(input) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    crypto.Crypto.bls12_381.g2Mul(input[0..input_len], out_buf[0..256]) catch |err| return blsErrorToCode(err);
    return PRIMITIVES_SUCCESS;
}

/// BLS12-381 G2 multi-scalar multiplication (EIP-2537 BLS12_G2MSM).
/// input: 288 * k bytes (k >= 1). out_buf: >= 256 bytes.
export fn primitives_bls12_381_g2_msm(
    input: [*]const u8,
    input_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (input_len == 0 or input_len % 288 != 0 or out_len < 256) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (@intFromPtr(input) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    crypto.Crypto.bls12_381.g2Msm(input[0..input_len], out_buf[0..256]) catch |err| return blsErrorToCode(err);
    return PRIMITIVES_SUCCESS;
}

/// BLS12-381 pairing check (EIP-2537 BLS12_PAIRING_CHECK).
/// input: 384 * k bytes (k >= 1). out_buf: >= 32 bytes (0x00..01 for true, 0x00..00 for false).
export fn primitives_bls12_381_pairing(
    input: [*]const u8,
    input_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (input_len == 0 or input_len % 384 != 0 or out_len < 32) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (@intFromPtr(input) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    crypto.Crypto.bls12_381.pairing(input[0..input_len], out_buf[0..32]) catch |err| return blsErrorToCode(err);
    return PRIMITIVES_SUCCESS;
}

/// BLS12-381 map Fp field element to G1 point (EIP-2537 BLS12_MAP_FP_TO_G1).
/// input: 64 bytes. out_buf: >= 128 bytes.
export fn primitives_bls12_381_map_fp_to_g1(
    input: [*]const u8,
    input_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (input_len != 64 or out_len < 128) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (@intFromPtr(input) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    crypto.Crypto.bls12_381.mapFpToG1(input[0..input_len], out_buf[0..128]) catch |err| return blsErrorToCode(err);
    return PRIMITIVES_SUCCESS;
}

/// BLS12-381 map Fp2 field element to G2 point (EIP-2537 BLS12_MAP_FP2_TO_G2).
/// input: 128 bytes. out_buf: >= 256 bytes.
export fn primitives_bls12_381_map_fp2_to_g2(
    input: [*]const u8,
    input_len: usize,
    out_buf: [*]u8,
    out_len: usize,
) c_int {
    if (is_wasm_target) return PRIMITIVES_ERROR_UNSUPPORTED_TYPE;
    if (input_len != 128 or out_len < 256) return PRIMITIVES_ERROR_INVALID_LENGTH;
    if (@intFromPtr(input) == 0) return PRIMITIVES_ERROR_INVALID_INPUT;
    crypto.Crypto.bls12_381.mapFp2ToG2(input[0..input_len], out_buf[0..256]) catch |err| return blsErrorToCode(err);
    return PRIMITIVES_SUCCESS;
}

// ============================================================================
// C API tests
// ============================================================================

test "primitives_bytes_to_hex requires room for the NUL terminator" {
    const data = [_]u8{ 0xde, 0xad };
    var buf: [7]u8 = @as([7]u8, @splat(0xaa));
    // "0xdead" is 6 chars; 6 bytes leaves no room for the NUL
    try std.testing.expectEqual(PRIMITIVES_ERROR_INVALID_LENGTH, primitives_bytes_to_hex(&data, data.len, &buf, 6));
    try std.testing.expectEqual(@as(u8, 0xaa), buf[6]);
    try std.testing.expectEqual(@as(c_int, 6), primitives_bytes_to_hex(&data, data.len, &buf, 7));
    try std.testing.expectEqualStrings("0xdead\x00", &buf);
}

test "secp256k1Sign export is RFC 6979 (matches noble/viem/ox/ethers and the core signer)" {
    // Vector: private key 1, digest below; reference signature agreed byte-for-byte
    // by Voltaire Pure TS, viem, ox and ethers (scripts/run-benchmarks.ts parity gate).
    var priv = @as([32]u8, @splat(0));
    priv[31] = 1;
    var hash: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&hash, "219bbbe59eff67cf52a3d812a0163c8d9fb3f45bb4511e0d64864fadf4bfd024");
    var expected: [64]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected, "5906f23accba9ace46908e98b3af11aa7abbd524539995246143494bf6666a54" ++
        "53a0aa129822efcb94d9b4870fb8e49be5cbe3091b4f5feb70446215a8a41a53");
    var sig: [64]u8 = undefined;
    var recid: [1]u8 = undefined;
    try std.testing.expectEqual(@as(c_int, 0), secp256k1Sign(&hash, &priv, &sig, &recid));
    try std.testing.expectEqualSlices(u8, &expected, &sig);
    try std.testing.expectEqual(@as(u8, 1), recid[0]);
    const core = try crypto.Crypto.unaudited_signHash(hash, priv);
    try std.testing.expectEqual(core.r, std.mem.readInt(u256, sig[0..32], .big));
    try std.testing.expectEqual(core.s, std.mem.readInt(u256, sig[32..64], .big));
    // Zero and >= n private keys are rejected.
    const zero = @as([32]u8, @splat(0));
    try std.testing.expectEqual(@as(c_int, 1), secp256k1Sign(&hash, &zero, &sig, &recid));
}

test "primitives_hex_to_bytes decodes inputs larger than 4096 bytes and rejects malformed hex" {
    const n = 5000;
    var hex: [2 + 2 * n + 1]u8 = undefined;
    hex[0] = '0';
    hex[1] = 'x';
    for (0..n) |i| {
        hex[2 + 2 * i] = "0123456789abcdef"[(i >> 4) & 0xf];
        hex[3 + 2 * i] = "0123456789ABCDEF"[i & 0xf];
    }
    hex[2 + 2 * n] = 0;
    var out: [n]u8 = undefined;
    try std.testing.expectEqual(@as(c_int, n), primitives_hex_to_bytes(@ptrCast(&hex), &out, out.len));
    for (out, 0..) |b, i| try std.testing.expectEqual(@as(u8, @truncate(i)), b);
    try std.testing.expectEqual(PRIMITIVES_ERROR_INVALID_LENGTH, primitives_hex_to_bytes(@ptrCast(&hex), &out, n - 1));
    try std.testing.expectEqual(PRIMITIVES_ERROR_INVALID_HEX, primitives_hex_to_bytes("0x123", &out, out.len));
    try std.testing.expectEqual(PRIMITIVES_ERROR_INVALID_HEX, primitives_hex_to_bytes("0xzz", &out, out.len));
    try std.testing.expectEqual(PRIMITIVES_ERROR_INVALID_HEX, primitives_hex_to_bytes("abcd", &out, out.len));
    try std.testing.expectEqual(@as(c_int, 0), primitives_hex_to_bytes("0x", &out, out.len));
}

test "primitives_blob_from_data writes the field-element-safe layout of Blob.encodeBlobData" {
    const blob_module = primitives.Blob;
    const allocator = std.testing.allocator;
    const lens = [_]usize{ 0, 1, 27, 28, 1000, blob_module.MAX_DATA_PER_BLOB };
    const data = try allocator.alloc(u8, blob_module.MAX_DATA_PER_BLOB);
    defer allocator.free(data);
    @memset(data, 0xff);

    const out = try allocator.alloc(u8, blob_module.BYTES_PER_BLOB);
    defer allocator.free(out);
    const decoded = try allocator.alloc(u8, blob_module.MAX_DATA_PER_BLOB);
    defer allocator.free(decoded);

    for (lens) |len| {
        try std.testing.expectEqual(PRIMITIVES_SUCCESS, primitives_blob_from_data(data.ptr, len, out.ptr));

        // Top byte of every field element is 0x00
        var i: usize = 0;
        while (i < blob_module.BYTES_PER_BLOB) : (i += blob_module.BYTES_PER_FIELD_ELEMENT) {
            try std.testing.expectEqual(@as(u8, 0), out[i]);
        }

        const expected = try blob_module.encodeBlobData(allocator, data[0..len]);
        try std.testing.expectEqualSlices(u8, &expected, out);

        var out_len: usize = std.math.maxInt(usize);
        try std.testing.expectEqual(PRIMITIVES_SUCCESS, primitives_blob_to_data(out.ptr, decoded.ptr, &out_len));
        try std.testing.expectEqual(len, out_len);
        try std.testing.expectEqualSlices(u8, data[0..len], decoded[0..out_len]);
    }

    try std.testing.expectEqual(PRIMITIVES_ERROR_INVALID_LENGTH, primitives_blob_from_data(data.ptr, blob_module.MAX_DATA_PER_BLOB + 1, out.ptr));
}

test "primitives_blob_to_data rejects a declared length above MAX_DATA_PER_BLOB" {
    const blob_module = primitives.Blob;
    const allocator = std.testing.allocator;
    const blob = try allocator.alloc(u8, blob_module.BYTES_PER_BLOB);
    defer allocator.free(blob);
    @memset(blob, 0);
    std.mem.writeInt(u32, blob[1..5], blob_module.MAX_DATA_PER_BLOB + 1, .big);
    const out = try allocator.alloc(u8, blob_module.MAX_DATA_PER_BLOB);
    defer allocator.free(out);
    var out_len: usize = 0;
    try std.testing.expectEqual(PRIMITIVES_ERROR_INVALID_LENGTH, primitives_blob_to_data(blob.ptr, out.ptr, &out_len));
}

test "primitives_blob_estimate_count matches Blob.estimateBlobCount" {
    const blob_module = primitives.Blob;
    const sizes = [_]usize{ 0, 1, blob_module.MAX_DATA_PER_BLOB, blob_module.MAX_DATA_PER_BLOB + 1, blob_module.MAX_DATA_PER_BLOB * 6 };
    for (sizes) |n| {
        try std.testing.expectEqual(@as(u32, @intCast(blob_module.estimateBlobCount(n))), primitives_blob_estimate_count(n));
    }
    try std.testing.expectEqual(@as(u32, 1), primitives_blob_estimate_count(126_972));
    try std.testing.expectEqual(@as(u32, 2), primitives_blob_estimate_count(126_973));
    try std.testing.expectEqual(std.math.maxInt(u32), primitives_blob_estimate_count(std.math.maxInt(usize)));
    // Near maxInt(u32): must divide first, not saturate.
    try std.testing.expectEqual(@as(u32, 33_827), primitives_blob_estimate_count(4_294_967_295));
    try std.testing.expectEqual(@as(u32, 33_827), primitives_blob_estimate_count(@as(usize, std.math.maxInt(u32)) - 1));
}

test "primitives_tx_detect_type rejects empty input" {
    const empty = [_]u8{};
    try std.testing.expectEqual(PRIMITIVES_ERROR_INVALID_INPUT, primitives_tx_detect_type(&empty, 0));
    const typed = [_]u8{0x02};
    try std.testing.expectEqual(@as(c_int, 2), primitives_tx_detect_type(&typed, 1));
    const legacy = [_]u8{0xf8};
    try std.testing.expectEqual(@as(c_int, 0), primitives_tx_detect_type(&legacy, 1));
    const unknown = [_]u8{0x05};
    try std.testing.expectEqual(PRIMITIVES_ERROR_INVALID_INPUT, primitives_tx_detect_type(&unknown, 1));
}

test "blake2Hash uses the BLAKE2b parameter block digest length" {
    const empty = [_]u8{};
    var out32: [32]u8 = undefined;
    try std.testing.expectEqual(@as(c_int, PRIMITIVES_SUCCESS), blake2Hash(&empty, 0, &out32, 32));
    var expected: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected, "0e5751c026e543b2e8ab2eb06099daa1d1e5df47778f7787faab45cdf12fe3a8");
    try std.testing.expectEqualSlices(u8, &expected, &out32);

    var out64: [64]u8 = undefined;
    try std.testing.expectEqual(PRIMITIVES_ERROR_INVALID_INPUT, blake2Hash(&empty, 0, &out64, 0));
    try std.testing.expectEqual(PRIMITIVES_ERROR_INVALID_INPUT, blake2Hash(&empty, 0, &out64, 65));
}

test "KZG C API reports a missing trusted setup as KZG_NOT_LOADED" {
    crypto.c_kzg.freeTrustedSetup() catch {};
    const zero32 = @as([32]u8, @splat(0));
    var infinity = @as([48]u8, @splat(0));
    infinity[0] = 0xc0;
    try std.testing.expectEqual(PRIMITIVES_ERROR_KZG_NOT_LOADED, kzg_verify_proof(&infinity, &zero32, &zero32, &infinity));
    const blob = try std.testing.allocator.alloc(u8, KZG_BLOB_SIZE);
    defer std.testing.allocator.free(blob);
    @memset(blob, 0);
    var out48: [48]u8 = undefined;
    var out32: [32]u8 = undefined;
    try std.testing.expectEqual(PRIMITIVES_ERROR_KZG_NOT_LOADED, kzg_blob_to_commitment(blob.ptr, &out48));
    try std.testing.expectEqual(PRIMITIVES_ERROR_KZG_NOT_LOADED, kzg_compute_proof(blob.ptr, &zero32, &out48, &out32));
    try std.testing.expectEqual(PRIMITIVES_ERROR_KZG_NOT_LOADED, kzg_compute_blob_proof(blob.ptr, &infinity, &out48));
    try std.testing.expectEqual(PRIMITIVES_ERROR_KZG_NOT_LOADED, kzg_verify_blob_proof(blob.ptr, &infinity, &infinity));

    try std.testing.expectEqual(PRIMITIVES_SUCCESS, kzg_load_trusted_setup());
    defer _ = kzg_free_trusted_setup();
    try std.testing.expectEqual(@as(c_int, 1), kzg_verify_proof(&infinity, &zero32, &zero32, &infinity));
    // A malformed proof is still an invalid proof, not "not loaded"
    var bad = @as([48]u8, @splat(0xff));
    try std.testing.expectEqual(PRIMITIVES_ERROR_KZG_INVALID_PROOF, kzg_verify_proof(&infinity, &zero32, &zero32, &bad));
}

test "kzg_load_trusted_setup_bytes loads setup dynamically" {
    crypto.c_kzg.freeTrustedSetup() catch {};
    const empty = [_]u8{};
    try std.testing.expectEqual(PRIMITIVES_ERROR_INVALID_INPUT, kzg_load_trusted_setup_bytes(&empty, 0));
    const setup_bytes = crypto.c_kzg.embedded_trusted_setup;
    try std.testing.expectEqual(PRIMITIVES_SUCCESS, kzg_load_trusted_setup_bytes(setup_bytes.ptr, setup_bytes.len));
    defer _ = kzg_free_trusted_setup();
    const zero32 = @as([32]u8, @splat(0));
    var infinity = @as([48]u8, @splat(0));
    infinity[0] = 0xc0;
    try std.testing.expectEqual(@as(c_int, 1), kzg_verify_proof(&infinity, &zero32, &zero32, &infinity));
}

test "native BN254, ModExp, and BLS12-381 C API exports" {
    if (is_wasm_target) return error.SkipZigTest;

    // BN254 ECADD: (1, 2) + (1, 2) = 2*G1
    var add_in = @as([128]u8, @splat(0));
    add_in[31] = 1;
    add_in[63] = 2;
    add_in[95] = 1;
    add_in[127] = 2;
    var add_out: [64]u8 = undefined;
    try std.testing.expectEqual(PRIMITIVES_SUCCESS, primitives_bn254_ecadd(&add_in, add_in.len, &add_out, add_out.len));

    // BN254 ECMUL: (1, 2) * 2 == ECADD((1, 2), (1, 2))
    var mul_in = @as([96]u8, @splat(0));
    mul_in[31] = 1;
    mul_in[63] = 2;
    mul_in[95] = 2;
    var mul_out: [64]u8 = undefined;
    try std.testing.expectEqual(PRIMITIVES_SUCCESS, primitives_bn254_ecmul(&mul_in, mul_in.len, &mul_out, mul_out.len));
    try std.testing.expectEqualSlices(u8, &add_out, &mul_out);

    // BN254 ECPAIRING: empty input -> 1
    var pair_out: [32]u8 = undefined;
    const empty = [_]u8{};
    try std.testing.expectEqual(PRIMITIVES_SUCCESS, primitives_bn254_ecpairing(&empty, 0, &pair_out, pair_out.len));
    try std.testing.expectEqual(@as(u8, 1), pair_out[31]);

    // ModExp: 2^10 mod 1000 = 24
    const base = [_]u8{2};
    const exp = [_]u8{10};
    const mod_bytes = [_]u8{ 0x03, 0xe8 };
    var modexp_out: [2]u8 = undefined;
    try std.testing.expectEqual(
        PRIMITIVES_SUCCESS,
        primitives_modexp(&base, base.len, &exp, exp.len, &mod_bytes, mod_bytes.len, &modexp_out, modexp_out.len),
    );
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0x00, 0x18 }, &modexp_out);

    // BLS12-381 G1ADD(O, O) = O, PAIRING(O, O) = 1, MAP_FP_TO_G1(0) != O
    const zeros512 = @as([512]u8, @splat(0));
    var g1_out: [128]u8 = undefined;
    try std.testing.expectEqual(PRIMITIVES_SUCCESS, primitives_bls12_381_g1_add(&zeros512, 256, &g1_out, g1_out.len));
    try std.testing.expect(std.mem.allEqual(u8, &g1_out, 0));

    var bls_pair_out: [32]u8 = undefined;
    try std.testing.expectEqual(PRIMITIVES_SUCCESS, primitives_bls12_381_pairing(&zeros512, 384, &bls_pair_out, bls_pair_out.len));
    try std.testing.expectEqual(@as(u8, 1), bls_pair_out[31]);

    try std.testing.expectEqual(PRIMITIVES_SUCCESS, primitives_bls12_381_map_fp_to_g1(&zeros512, 64, &g1_out, g1_out.len));
    try std.testing.expect(!std.mem.allEqual(u8, &g1_out, 0));
}

// WASM reactor pattern - main() is required for executable builds but not called
// JavaScript will invoke exported functions directly
// Only define main() for WASM targets (not for native C library builds)
fn wasmMain(argc: i32, argv: [*][*:0]u8) callconv(.c) i32 {
    _ = argc;
    _ = argv;
    // Entry point required for WASM executable, but unused in reactor pattern
    return 0;
}

comptime {
    if (builtin.target.cpu.arch == .wasm32 or builtin.target.cpu.arch == .wasm64) {
        // Export a public main() function for WASM executables
        // This is required for WASM executable format but never actually called
        @export(&wasmMain, .{ .name = "main", .linkage = .strong });
    }
}

test "ABI encode exports accept string values without freeing caller JSON" {
    const allocator = std.testing.allocator;
    const values = [_]primitives.Abi.AbiValue{.{ .string = "hi" }};
    var out: [256]u8 = undefined;

    const params = try primitives.Abi.encodeAbiParameters(allocator, &values);
    defer allocator.free(params);
    const n_params = primitives_abi_encode_parameters("[\"string\"]", "[\"hi\"]", &out, out.len);
    try std.testing.expectEqual(@as(c_int, @intCast(params.len)), n_params);
    try std.testing.expectEqualSlices(u8, params, out[0..params.len]);

    const selector = primitives.Abi.computeSelector("f(string)");
    const call = try primitives.Abi.encodeFunctionData(allocator, selector, &values);
    defer allocator.free(call);
    const n_call = primitives_abi_encode_function_data("f(string)", "[\"string\"]", "[\"hi\"]", &out, out.len);
    try std.testing.expectEqual(@as(c_int, @intCast(call.len)), n_call);
    try std.testing.expectEqualSlices(u8, call, out[0..call.len]);

    const packed_bytes = try primitives.Abi.encodePacked(allocator, &values);
    defer allocator.free(packed_bytes);
    const n_packed = primitives_abi_encode_packed("[\"string\"]", "[\"hi\"]", &out, out.len);
    try std.testing.expectEqual(@as(c_int, @intCast(packed_bytes.len)), n_packed);
    try std.testing.expectEqualSlices(u8, packed_bytes, out[0..packed_bytes.len]);
}
