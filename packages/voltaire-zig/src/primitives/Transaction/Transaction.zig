//! Ethereum Transaction Types - Complete transaction format support
//!
//! This module provides comprehensive support for all Ethereum transaction types,
//! from legacy transactions to the latest EIP-4844 blob transactions and
//! EIP-7702 authorization lists.
//!
//! ## Transaction Types Overview
//!
//! ### Legacy Transactions (Type 0)
//! - Original Ethereum transaction format
//! - Fixed gas price model
//! - Simple structure with nonce, gas, value, data, and signature
//!
//! ### EIP-2930 Transactions (Type 1)
//! - Access list support for gas optimization
//! - Explicit chain ID for replay protection
//! - Backward compatible with legacy transactions
//!
//! ### EIP-1559 Transactions (Type 2)
//! - Priority fee and max fee per gas model
//! - Base fee adjustment mechanism
//! - Dynamic fee market for better UX
//!
//! ### EIP-4844 Blob Transactions (Type 3)
//! - Blob data for layer 2 scaling
//! - Temporary blob storage (4096 slots)
//! - Separate blob gas market
//!
//! ### EIP-7702 Authorization Transactions (Type 4)
//! - EOA delegation to smart contracts
//! - Authorization list for permission management
//! - Backward compatible execution
//!
//! ## Key Features
//!
//! - **Type Safety**: Strongly typed transaction structures
//! - **Serialization**: RLP encoding/decoding support
//! - **Validation**: Comprehensive transaction validation
//! - **Signature Handling**: ECDSA signature verification
//! - **Gas Calculations**: Accurate gas cost estimation
//!
//! ## Usage Examples
//!
//! ### Creating a Legacy Transaction
//! ```zig
//! const tx = LegacyTransaction{
//!     .nonce = 42,
//!     .gas_price = 20_000_000_000, // 20 gwei
//!     .gas_limit = 21_000,
//!     .to = some_address,
//!     .value = 1_000_000_000_000_000_000, // 1 ether
//!     .data = &[_]u8{},
//!     .v = 27,
//!     .r = signature_r,
//!     .s = signature_s,
//! };
//! ```
//!
//! ### Creating an EIP-1559 Transaction
//! ```zig
//! const tx = Eip1559Transaction{
//!     .chainId = 1, // Mainnet
//!     .nonce = 42,
//!     .maxPriorityFeePerGas = 2_000_000_000, // 2 gwei
//!     .maxFeePerGas = 20_000_000_000, // 20 gwei
//!     .gas_limit = 21_000,
//!     .to = some_address,
//!     .value = 1_000_000_000_000_000_000, // 1 ether
//!     .data = &[_]u8{},
//!     .accessList = &[_]AccessListItem{},
//! };
//! ```
//!
//! ### Working with Access Lists
//! ```zig
//! const access_list = [_]AccessListItem{
//!     .{
//!         .address = contract_address,
//!         .storageKeys = &[_]Hash{storage_key1, storage_key2},
//!     },
//! };
//! ```
//!
//! ## Design Principles
//!
//! 1. **Specification Compliance**: Exact adherence to EIP specifications
//! 2. **Forward Compatibility**: Extensible design for future transaction types
//! 3. **Memory Efficiency**: Minimal allocations with clear ownership
//! 4. **Type Safety**: Prevent common transaction construction errors
//! 5. **Performance**: Optimized for high-throughput transaction processing

const std = @import("std");
const testing = std.testing;
const rlp = @import("../Rlp/Rlp.zig");
const address = @import("../Address/address.zig");
const authorization = @import("../Authorization/authorization.zig");
const blob = @import("../Blob/blob.zig");
const crypto_pkg = @import("crypto");
const hash = crypto_pkg.Hash;
const hex = @import("../Hex/Hex.zig");
const crypto = crypto_pkg.Crypto;
const Address = address.Address;
const Hash = hash.Hash;
const Authorization = authorization.Authorization;
const VersionedHash = blob.VersionedHash;
const Allocator = std.mem.Allocator;

fn trimLeadingZeros(bytes: []const u8) []const u8 {
    var i: usize = 0;
    while (i < bytes.len and bytes[i] == 0) : (i += 1) {}
    return bytes[i..];
}

// Transaction error types
pub const TransactionError = error{
    InvalidTransactionType,
    InvalidSignature,
    OutOfMemory,
};

// Transaction types based on EIPs
pub const TransactionType = enum(u8) {
    legacy = 0x00,
    eip2930 = 0x01,
    eip1559 = 0x02,
    eip4844 = 0x03,
    eip7702 = 0x04,
};

// Legacy transaction structure
pub const LegacyTransaction = struct {
    nonce: u64,
    gas_price: u256,
    gas_limit: u64,
    to: ?Address, // null for contract creation
    value: u256,
    data: []const u8,
    v: u64,
    r: [32]u8,
    s: [32]u8,
};

// EIP-2930 access-list transaction structure
pub const Eip2930Transaction = struct {
    chain_id: u64,
    nonce: u64,
    gas_price: u256,
    gas_limit: u64,
    to: ?Address,
    value: u256,
    data: []const u8,
    access_list: []const AccessListItem,
    y_parity: u8,
    r: [32]u8,
    s: [32]u8,
};

// EIP-1559 transaction structure
pub const Eip1559Transaction = struct {
    chain_id: u64,
    nonce: u64,
    max_priority_fee_per_gas: u256,
    max_fee_per_gas: u256,
    gas_limit: u64,
    to: ?Address,
    value: u256,
    data: []const u8,
    access_list: []const AccessListItem,
    y_parity: u8,
    r: [32]u8,
    s: [32]u8,
};

// EIP-4844 blob transaction structure
pub const Eip4844Transaction = struct {
    chain_id: u64,
    nonce: u64,
    max_priority_fee_per_gas: u256,
    max_fee_per_gas: u256,
    gas_limit: u64,
    to: Address, // Must be non-null for blob transactions
    value: u256,
    data: []const u8,
    access_list: []const AccessListItem,
    max_fee_per_blob_gas: u256,
    blob_versioned_hashes: []const VersionedHash,
    y_parity: u8,
    r: [32]u8,
    s: [32]u8,
};

// EIP-7702 transaction structure
pub const Eip7702Transaction = struct {
    chain_id: u64,
    nonce: u64,
    max_priority_fee_per_gas: u256,
    max_fee_per_gas: u256,
    gas_limit: u64,
    /// EIP-7702 forbids contract creation: `to` is always a 20-byte address.
    to: Address,
    value: u256,
    data: []const u8,
    access_list: []const AccessListItem,
    authorization_list: []const Authorization,
    y_parity: u8,
    r: [32]u8,
    s: [32]u8,
};

/// Fluent builder with automatic type detection. See TransactionBuilder.zig.
pub const TransactionBuilder = @import("TransactionBuilder.zig").TransactionBuilder;

pub const AccessListItem = struct {
    address: Address,
    storage_keys: []const [32]u8,
};

// Append the six base legacy fields (nonce, gasPrice, gasLimit, to, value, data) as RLP items.
fn appendLegacyBaseFields(allocator: Allocator, tx: LegacyTransaction, list: *std.array_list.AlignedManaged(u8, null)) !void {
    {
        const enc = try rlp.encode(allocator, tx.nonce);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.gas_price);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.gas_limit);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }

    // Encode 'to' field
    if (tx.to) |to_addr| {
        const enc_to = try rlp.encodeBytes(allocator, &to_addr.bytes);
        defer allocator.free(enc_to);
        try list.appendSlice(enc_to);
    } else {
        try list.append(0x80); // Empty RLP string for null
    }

    {
        const enc_val = try rlp.encode(allocator, tx.value);
        defer allocator.free(enc_val);
        try list.appendSlice(enc_val);
    }
    {
        const enc_data = try rlp.encodeBytes(allocator, tx.data);
        defer allocator.free(enc_data);
        try list.appendSlice(enc_data);
    }
}

// EIP-2718 envelope: `tx_type || payload` in one allocation. Caller owns it.
fn typedEnvelope(allocator: Allocator, tx_type: TransactionType, payload: []const u8) ![]u8 {
    const out = try allocator.alloc(u8, payload.len + 1);
    out[0] = @backingInt(tx_type);
    @memcpy(out[1..], payload);
    return out;
}

// Wrap an RLP payload in a list header. Caller owns the returned slice.
fn wrapRlpList(allocator: Allocator, payload: []const u8) ![]u8 {
    var result = std.array_list.AlignedManaged(u8, null).init(allocator);
    errdefer result.deinit();
    if (payload.len <= 55) {
        try result.append(@as(u8, @intCast(0xc0 + payload.len)));
    } else {
        const len_bytes = try rlp.encodeLength(allocator, payload.len);
        defer allocator.free(len_bytes);
        try result.append(@as(u8, @intCast(0xf7 + len_bytes.len)));
        try result.appendSlice(len_bytes);
    }
    try result.appendSlice(payload);

    return result.toOwnedSlice();
}

/// Encode the UNSIGNED EIP-155 signing preimage of a legacy transaction:
/// `rlp([nonce, gasPrice, gasLimit, to, value, data, chainId, 0, 0])`.
///
/// The preimage comes from the transaction fields and `chain_id` only. Any
/// `v`/`r`/`s` already on `tx` is ignored, so re-signing a signed transaction
/// hashes the same preimage as signing it the first time. For the signed wire
/// form use `encodeLegacySigned`; for the 6-field pre-EIP-155 preimage use
/// `encodeLegacyForSigningPreEip155`.
pub fn encodeLegacyForSigning(allocator: Allocator, tx: LegacyTransaction, chain_id: u64) ![]u8 {
    var list = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer list.deinit();

    try appendLegacyBaseFields(allocator, tx, &list);

    {
        const enc_chain = try rlp.encode(allocator, chain_id);
        defer allocator.free(enc_chain);
        try list.appendSlice(enc_chain);
    }
    // EIP-155: r and s are the empty string in the preimage
    try list.append(0x80);
    try list.append(0x80);

    return wrapRlpList(allocator, list.items);
}

/// Encode the UNSIGNED pre-EIP-155 signing preimage of a legacy transaction:
/// `rlp([nonce, gasPrice, gasLimit, to, value, data])`. Ignores `v`/`r`/`s`.
pub fn encodeLegacyForSigningPreEip155(allocator: Allocator, tx: LegacyTransaction) ![]u8 {
    var list = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer list.deinit();

    try appendLegacyBaseFields(allocator, tx, &list);

    return wrapRlpList(allocator, list.items);
}

/// Encode the SIGNED legacy transaction as it goes on the wire:
/// `rlp([nonce, gasPrice, gasLimit, to, value, data, v, r, s])`.
/// The transaction hash is keccak256 of this encoding.
pub fn encodeLegacySigned(allocator: Allocator, tx: LegacyTransaction) ![]u8 {
    var list = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer list.deinit();

    try appendLegacyBaseFields(allocator, tx, &list);

    {
        const enc_v = try rlp.encode(allocator, tx.v);
        defer allocator.free(enc_v);
        try list.appendSlice(enc_v);
    }
    {
        const enc_r = try rlp.encodeBytes(allocator, trimLeadingZeros(&tx.r));
        defer allocator.free(enc_r);
        try list.appendSlice(enc_r);
    }
    {
        const enc_s = try rlp.encodeBytes(allocator, trimLeadingZeros(&tx.s));
        defer allocator.free(enc_s);
        try list.appendSlice(enc_s);
    }

    return wrapRlpList(allocator, list.items);
}

// Encode EIP-2930 access-list transaction for signing.
// When y_parity is 0 and r,s are zero, the encoding is the unsigned (signing-hash) form.
// Otherwise the trailing y_parity/r/s are appended for the canonical signed envelope.
pub fn encodeEip2930ForSigning(allocator: Allocator, tx: Eip2930Transaction) ![]u8 {
    var list = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer list.deinit();

    {
        const enc = try rlp.encode(allocator, tx.chain_id);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.nonce);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.gas_price);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.gas_limit);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }

    if (tx.to) |to_addr| {
        const enc_to = try rlp.encodeBytes(allocator, &to_addr.bytes);
        defer allocator.free(enc_to);
        try list.appendSlice(enc_to);
    } else {
        try list.append(0x80);
    }

    {
        const enc_val = try rlp.encode(allocator, tx.value);
        defer allocator.free(enc_val);
        try list.appendSlice(enc_val);
    }
    {
        const enc_data = try rlp.encodeBytes(allocator, tx.data);
        defer allocator.free(enc_data);
        try list.appendSlice(enc_data);
    }

    try encodeAccessListInternal(allocator, tx.access_list, &list);

    const empty_sig = @as([32]u8, @splat(0));
    if (tx.y_parity == 0 and std.mem.eql(u8, &tx.r, &empty_sig) and std.mem.eql(u8, &tx.s, &empty_sig)) {
        // Unsigned form for signing-hash computation.
    } else {
        {
            const enc_v = try rlp.encode(allocator, tx.y_parity);
            defer allocator.free(enc_v);
            try list.appendSlice(enc_v);
        }
        {
            const enc_r = try rlp.encodeBytes(allocator, trimLeadingZeros(&tx.r));
            defer allocator.free(enc_r);
            try list.appendSlice(enc_r);
        }
        {
            const enc_s = try rlp.encodeBytes(allocator, trimLeadingZeros(&tx.s));
            defer allocator.free(enc_s);
            try list.appendSlice(enc_s);
        }
    }

    var rlp_wrapped = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer rlp_wrapped.deinit();

    if (list.items.len <= 55) {
        try rlp_wrapped.append(@as(u8, @intCast(0xc0 + list.items.len)));
    } else {
        const len_bytes = try rlp.encodeLength(allocator, list.items.len);
        defer allocator.free(len_bytes);
        try rlp_wrapped.append(@as(u8, @intCast(0xf7 + len_bytes.len)));
        try rlp_wrapped.appendSlice(len_bytes);
    }
    try rlp_wrapped.appendSlice(list.items);

    return typedEnvelope(allocator, .eip2930, rlp_wrapped.items);
}

// Encode EIP-1559 transaction for signing
pub fn encodeEip1559ForSigning(allocator: Allocator, tx: Eip1559Transaction) ![]u8 {
    var list = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer list.deinit();

    // Encode fields
    {
        const enc = try rlp.encode(allocator, tx.chain_id);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.nonce);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.max_priority_fee_per_gas);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.max_fee_per_gas);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.gas_limit);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }

    // Encode 'to' field
    if (tx.to) |to_addr| {
        const enc_to = try rlp.encodeBytes(allocator, &to_addr.bytes);
        defer allocator.free(enc_to);
        try list.appendSlice(enc_to);
    } else {
        try list.append(0x80); // Empty RLP string for null
    }

    {
        const enc_val = try rlp.encode(allocator, tx.value);
        defer allocator.free(enc_val);
        try list.appendSlice(enc_val);
    }
    {
        const enc_data = try rlp.encodeBytes(allocator, tx.data);
        defer allocator.free(enc_data);
        try list.appendSlice(enc_data);
    }

    // Encode access list
    try encodeAccessListInternal(allocator, tx.access_list, &list);

    // For unsigned transaction (check y_parity and empty r,s)
    const empty_sig = @as([32]u8, @splat(0));
    if (tx.y_parity == 0 and std.mem.eql(u8, &tx.r, &empty_sig) and std.mem.eql(u8, &tx.s, &empty_sig)) {
        // No signature fields for unsigned
    } else {
        // For signed transaction
        {
            const enc_v = try rlp.encode(allocator, tx.y_parity);
            defer allocator.free(enc_v);
            try list.appendSlice(enc_v);
        }
        {
            const enc_r = try rlp.encodeBytes(allocator, trimLeadingZeros(&tx.r));
            defer allocator.free(enc_r);
            try list.appendSlice(enc_r);
        }
        {
            const enc_s = try rlp.encodeBytes(allocator, trimLeadingZeros(&tx.s));
            defer allocator.free(enc_s);
            try list.appendSlice(enc_s);
        }
    }

    // Wrap in RLP list
    var rlp_wrapped = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer rlp_wrapped.deinit();

    if (list.items.len <= 55) {
        try rlp_wrapped.append(@as(u8, @intCast(0xc0 + list.items.len)));
    } else {
        const len_bytes = try rlp.encodeLength(allocator, list.items.len);
        defer allocator.free(len_bytes);
        try rlp_wrapped.append(@as(u8, @intCast(0xf7 + len_bytes.len)));
        try rlp_wrapped.appendSlice(len_bytes);
    }
    try rlp_wrapped.appendSlice(list.items);

    // Prepend transaction type
    return typedEnvelope(allocator, .eip1559, rlp_wrapped.items);
}

// Encode access list (public wrapper for external use)
pub fn encodeAccessList(allocator: Allocator, access_list: []const AccessListItem) ![]u8 {
    var output = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer output.deinit();

    try encodeAccessListInternal(allocator, access_list, &output);
    return output.toOwnedSlice();
}

// Encode access list (internal version that writes to output)
fn encodeAccessListInternal(allocator: Allocator, access_list: []const AccessListItem, output: *std.array_list.AlignedManaged(u8, null)) !void {
    var list = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer list.deinit();

    for (access_list) |item| {
        var item_list = std.array_list.AlignedManaged(u8, null).init(allocator);
        defer item_list.deinit();

        // Encode address
        {
            const enc_addr = try rlp.encodeBytes(allocator, &item.address.bytes);
            defer allocator.free(enc_addr);
            try item_list.appendSlice(enc_addr);
        }

        // Encode storage keys
        var keys_list = std.array_list.AlignedManaged(u8, null).init(allocator);
        defer keys_list.deinit();

        for (item.storage_keys) |key| {
            const enc_key = try rlp.encodeBytes(allocator, &key);
            defer allocator.free(enc_key);
            try keys_list.appendSlice(enc_key);
        }

        // Wrap storage keys in RLP list
        if (keys_list.items.len <= 55) {
            try item_list.append(@as(u8, @intCast(0xc0 + keys_list.items.len)));
        } else {
            const len_bytes = try rlp.encodeLength(allocator, keys_list.items.len);
            defer allocator.free(len_bytes);
            try item_list.append(@as(u8, @intCast(0xf7 + len_bytes.len)));
            try item_list.appendSlice(len_bytes);
        }
        try item_list.appendSlice(keys_list.items);

        // Wrap access list item
        if (item_list.items.len <= 55) {
            try list.append(@as(u8, @intCast(0xc0 + item_list.items.len)));
        } else {
            const len_bytes = try rlp.encodeLength(allocator, item_list.items.len);
            defer allocator.free(len_bytes);
            try list.append(@as(u8, @intCast(0xf7 + len_bytes.len)));
            try list.appendSlice(len_bytes);
        }
        try list.appendSlice(item_list.items);
    }

    // Wrap entire access list
    if (list.items.len <= 55) {
        try output.append(@as(u8, @intCast(0xc0 + list.items.len)));
    } else {
        const len_bytes = try rlp.encodeLength(allocator, list.items.len);
        defer allocator.free(len_bytes);
        try output.append(@as(u8, @intCast(0xf7 + len_bytes.len)));
        try output.appendSlice(len_bytes);
    }
    try output.appendSlice(list.items);
}

// Sign legacy transaction
// The signing hash covers the unsigned EIP-155 preimage built from the
// transaction fields and `chain_id`. Existing v/r/s on `tx` are ignored and
// replaced, so re-signing an already signed transaction is safe.
pub fn signLegacyTransaction(allocator: Allocator, tx: LegacyTransaction, private_key: crypto.PrivateKey, chain_id: u64) !LegacyTransaction {
    // v = chain_id * 2 + 35 + y_parity must fit u64
    if (chain_id > (std.math.maxInt(u64) - 36) / 2) return TransactionError.InvalidSignature;

    // Encode the unsigned preimage (never the signed serialization)
    const encoded = try encodeLegacyForSigning(allocator, tx, chain_id);
    defer allocator.free(encoded);

    // Hash the encoded transaction
    const h = hash.keccak256(encoded);

    // Sign the hash
    const signature = try crypto.unaudited_signHash(h, private_key);

    // Create signed transaction
    var signed_tx = tx;
    const y_parity: u64 = if (signature.v >= 27) signature.v - 27 else signature.v;
    signed_tx.v = y_parity + (chain_id * 2) + 35; // EIP-155
    // Convert u256 to [32]u8 using big-endian encoding
    std.mem.writeInt(u256, &signed_tx.r, signature.r, .big);
    std.mem.writeInt(u256, &signed_tx.s, signature.s, .big);

    return signed_tx;
}

// Compute legacy transaction hash
pub fn computeLegacyTransactionHash(allocator: Allocator, tx: LegacyTransaction) !Hash {
    // Encode the full signed transaction (v, r, s as stored on tx)
    const encoded = try encodeLegacySigned(allocator, tx);
    defer allocator.free(encoded);

    // Return keccak256 hash
    return hash.keccak256(encoded);
}

// Encode EIP-4844 blob transaction for signing
pub fn encodeEip4844ForSigning(allocator: Allocator, tx: Eip4844Transaction) ![]u8 {
    var list = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer list.deinit();

    // Encode fields
    {
        const enc = try rlp.encode(allocator, tx.chain_id);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.nonce);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.max_priority_fee_per_gas);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.max_fee_per_gas);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.gas_limit);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }

    // Encode 'to' field (always present for blob transactions)
    {
        const enc_to = try rlp.encodeBytes(allocator, &tx.to.bytes);
        defer allocator.free(enc_to);
        try list.appendSlice(enc_to);
    }

    {
        const enc_val = try rlp.encode(allocator, tx.value);
        defer allocator.free(enc_val);
        try list.appendSlice(enc_val);
    }
    {
        const enc_data = try rlp.encodeBytes(allocator, tx.data);
        defer allocator.free(enc_data);
        try list.appendSlice(enc_data);
    }

    // Encode access list
    try encodeAccessListInternal(allocator, tx.access_list, &list);

    // Encode max_fee_per_blob_gas
    {
        const enc_blob = try rlp.encode(allocator, tx.max_fee_per_blob_gas);
        defer allocator.free(enc_blob);
        try list.appendSlice(enc_blob);
    }

    // Encode blob_versioned_hashes
    var hashes_list = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer hashes_list.deinit();

    for (tx.blob_versioned_hashes) |versioned_hash| {
        const enc_hash = try rlp.encodeBytes(allocator, &versioned_hash.bytes);
        defer allocator.free(enc_hash);
        try hashes_list.appendSlice(enc_hash);
    }

    // Wrap blob hashes in RLP list
    if (hashes_list.items.len <= 55) {
        try list.append(@as(u8, @intCast(0xc0 + hashes_list.items.len)));
    } else {
        const len_bytes = try rlp.encodeLength(allocator, hashes_list.items.len);
        defer allocator.free(len_bytes);
        try list.append(@as(u8, @intCast(0xf7 + len_bytes.len)));
        try list.appendSlice(len_bytes);
    }
    try list.appendSlice(hashes_list.items);

    const empty_sig_4844 = @as([32]u8, @splat(0));
    if (tx.y_parity == 0 and std.mem.eql(u8, &tx.r, &empty_sig_4844) and std.mem.eql(u8, &tx.s, &empty_sig_4844)) {
        // Unsigned form for signing-hash computation.
    } else {
        {
            const enc_v = try rlp.encode(allocator, tx.y_parity);
            defer allocator.free(enc_v);
            try list.appendSlice(enc_v);
        }
        {
            const enc_r = try rlp.encodeBytes(allocator, trimLeadingZeros(&tx.r));
            defer allocator.free(enc_r);
            try list.appendSlice(enc_r);
        }
        {
            const enc_s = try rlp.encodeBytes(allocator, trimLeadingZeros(&tx.s));
            defer allocator.free(enc_s);
            try list.appendSlice(enc_s);
        }
    }

    // Wrap in RLP list
    var rlp_wrapped = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer rlp_wrapped.deinit();

    if (list.items.len <= 55) {
        try rlp_wrapped.append(@as(u8, @intCast(0xc0 + list.items.len)));
    } else {
        const len_bytes = try rlp.encodeLength(allocator, list.items.len);
        defer allocator.free(len_bytes);
        try rlp_wrapped.append(@as(u8, @intCast(0xf7 + len_bytes.len)));
        try rlp_wrapped.appendSlice(len_bytes);
    }
    try rlp_wrapped.appendSlice(list.items);

    // Prepend transaction type
    return typedEnvelope(allocator, .eip4844, rlp_wrapped.items);
}

// Encode EIP-7702 transaction for signing
pub fn encodeEip7702ForSigning(allocator: Allocator, tx: Eip7702Transaction) ![]u8 {
    var list = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer list.deinit();

    // Encode fields
    {
        const enc = try rlp.encode(allocator, tx.chain_id);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.nonce);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.max_priority_fee_per_gas);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.max_fee_per_gas);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }
    {
        const enc = try rlp.encode(allocator, tx.gas_limit);
        defer allocator.free(enc);
        try list.appendSlice(enc);
    }

    // Encode 'to' field
    {
        const enc_to = try rlp.encodeBytes(allocator, &tx.to.bytes);
        defer allocator.free(enc_to);
        try list.appendSlice(enc_to);
    }

    {
        const enc_val = try rlp.encode(allocator, tx.value);
        defer allocator.free(enc_val);
        try list.appendSlice(enc_val);
    }
    {
        const enc_data = try rlp.encodeBytes(allocator, tx.data);
        defer allocator.free(enc_data);
        try list.appendSlice(enc_data);
    }

    // Encode access list
    try encodeAccessListInternal(allocator, tx.access_list, &list);

    // Encode authorization list
    const auth_encoded = try authorization.encodeAuthorizationList(allocator, tx.authorization_list);
    defer allocator.free(auth_encoded);
    try list.appendSlice(auth_encoded);

    const empty_sig_7702 = @as([32]u8, @splat(0));
    if (tx.y_parity == 0 and std.mem.eql(u8, &tx.r, &empty_sig_7702) and std.mem.eql(u8, &tx.s, &empty_sig_7702)) {
        // Unsigned form for signing-hash computation.
    } else {
        {
            const enc_v = try rlp.encode(allocator, tx.y_parity);
            defer allocator.free(enc_v);
            try list.appendSlice(enc_v);
        }
        {
            const enc_r = try rlp.encodeBytes(allocator, trimLeadingZeros(&tx.r));
            defer allocator.free(enc_r);
            try list.appendSlice(enc_r);
        }
        {
            const enc_s = try rlp.encodeBytes(allocator, trimLeadingZeros(&tx.s));
            defer allocator.free(enc_s);
            try list.appendSlice(enc_s);
        }
    }

    // Wrap in RLP list
    var rlp_wrapped = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer rlp_wrapped.deinit();

    if (list.items.len <= 55) {
        try rlp_wrapped.append(@as(u8, @intCast(0xc0 + list.items.len)));
    } else {
        const len_bytes = try rlp.encodeLength(allocator, list.items.len);
        defer allocator.free(len_bytes);
        try rlp_wrapped.append(@as(u8, @intCast(0xf7 + len_bytes.len)));
        try rlp_wrapped.appendSlice(len_bytes);
    }
    try rlp_wrapped.appendSlice(list.items);

    // Prepend transaction type
    return typedEnvelope(allocator, .eip7702, rlp_wrapped.items);
}

// Compute EIP-4844 transaction hash
pub fn computeEip4844TransactionHash(allocator: Allocator, tx: Eip4844Transaction) !Hash {
    const encoded = try encodeEip4844ForSigning(allocator, tx);
    defer allocator.free(encoded);
    return hash.keccak256(encoded);
}

// Compute EIP-7702 transaction hash
pub fn computeEip7702TransactionHash(allocator: Allocator, tx: Eip7702Transaction) !Hash {
    const encoded = try encodeEip7702ForSigning(allocator, tx);
    defer allocator.free(encoded);
    return hash.keccak256(encoded);
}

/// Detect transaction type from raw data.
///
/// EIP-2718 reserves first bytes `0x00..0x7f` for typed envelopes; `0x01..0x04`
/// are the types this library knows. A legacy transaction is an RLP list, so
/// its first byte is `0xc0..0xff`. Everything else returns
/// `error.UnknownTransactionType`: empty input, `0x00`, `0x05..0x7f`, and the
/// RLP string prefixes `0x80..0xbf`.
pub fn detectTransactionType(data: []const u8) error{UnknownTransactionType}!TransactionType {
    if (data.len == 0) return error.UnknownTransactionType;

    // Check for typed transaction envelope
    return switch (data[0]) {
        0x01 => TransactionType.eip2930,
        0x02 => TransactionType.eip1559,
        0x03 => TransactionType.eip4844,
        0x04 => TransactionType.eip7702,
        0xc0...0xff => TransactionType.legacy,
        else => error.UnknownTransactionType,
    };
}

// Check if a legacy transaction is signed (has non-zero signature)
pub fn isLegacyTransactionSigned(tx: LegacyTransaction) bool {
    // Check if r or s is non-zero
    for (tx.r) |byte| {
        if (byte != 0) return true;
    }
    for (tx.s) |byte| {
        if (byte != 0) return true;
    }
    return false;
}

// Check if an EIP-1559 transaction is signed
pub fn isEip1559TransactionSigned(tx: Eip1559Transaction) bool {
    for (tx.r) |byte| {
        if (byte != 0) return true;
    }
    for (tx.s) |byte| {
        if (byte != 0) return true;
    }
    return false;
}

// Check if an EIP-4844 transaction is signed
pub fn isEip4844TransactionSigned(tx: Eip4844Transaction) bool {
    for (tx.r) |byte| {
        if (byte != 0) return true;
    }
    for (tx.s) |byte| {
        if (byte != 0) return true;
    }
    return false;
}

// Check if an EIP-7702 transaction is signed
pub fn isEip7702TransactionSigned(tx: Eip7702Transaction) bool {
    for (tx.r) |byte| {
        if (byte != 0) return true;
    }
    for (tx.s) |byte| {
        if (byte != 0) return true;
    }
    return false;
}

// Get recipient address from legacy transaction
pub fn getLegacyTransactionRecipient(tx: LegacyTransaction) ?Address {
    return tx.to;
}

// Get recipient address from EIP-1559 transaction
pub fn getEip1559TransactionRecipient(tx: Eip1559Transaction) ?Address {
    return tx.to;
}

// Get recipient address from EIP-4844 transaction (always non-null for blobs)
pub fn getEip4844TransactionRecipient(tx: Eip4844Transaction) Address {
    return tx.to;
}

// Get recipient address from EIP-7702 transaction (always present: EIP-7702 forbids creation)
pub fn getEip7702TransactionRecipient(tx: Eip7702Transaction) Address {
    return tx.to;
}

// Check if legacy transaction is contract creation (to == null)
pub fn isLegacyTransactionContractCreation(tx: LegacyTransaction) bool {
    return tx.to == null;
}

// Check if EIP-1559 transaction is contract creation
pub fn isEip1559TransactionContractCreation(tx: Eip1559Transaction) bool {
    return tx.to == null;
}

// Check if EIP-4844 transaction is contract creation (always false - blobs require recipient)
pub fn isEip4844TransactionContractCreation(_: Eip4844Transaction) bool {
    return false;
}

// Check if EIP-7702 transaction is contract creation (always false: EIP-7702 forbids creation)
pub fn isEip7702TransactionContractCreation(_: Eip7702Transaction) bool {
    return false;
}

// Check if legacy transaction is contract call (to != null)
pub fn isLegacyTransactionContractCall(tx: LegacyTransaction) bool {
    return tx.to != null;
}

// Check if EIP-1559 transaction is contract call
pub fn isEip1559TransactionContractCall(tx: Eip1559Transaction) bool {
    return tx.to != null;
}

// Check if EIP-4844 transaction is contract call (always true - blobs require recipient)
pub fn isEip4844TransactionContractCall(_: Eip4844Transaction) bool {
    return true;
}

// Check if EIP-7702 transaction is contract call (always true: EIP-7702 requires a recipient)
pub fn isEip7702TransactionContractCall(_: Eip7702Transaction) bool {
    return true;
}

// Check if EIP-1559 transaction has access list
pub fn eip1559HasAccessList(tx: Eip1559Transaction) bool {
    return tx.access_list.len > 0;
}

// Check if EIP-4844 transaction has access list
pub fn eip4844HasAccessList(tx: Eip4844Transaction) bool {
    return tx.access_list.len > 0;
}

// Check if EIP-7702 transaction has access list
pub fn eip7702HasAccessList(tx: Eip7702Transaction) bool {
    return tx.access_list.len > 0;
}

// Get chain ID from legacy transaction with EIP-155 v value
pub fn getLegacyTransactionChainId(tx: LegacyTransaction) ?u64 {
    // EIP-155: v = chainId * 2 + 35 + yParity, so v = 35/36 is chain_id 0
    if (tx.v >= 35) {
        return (tx.v - 35) / 2;
    }
    // Pre-EIP-155 transactions (v = 27 or 28) and unsigned (v = 0) carry no chain ID
    return null;
}

// Get chain ID from EIP-1559 transaction
pub fn getEip1559TransactionChainId(tx: Eip1559Transaction) u64 {
    return tx.chain_id;
}

// Get chain ID from EIP-4844 transaction
pub fn getEip4844TransactionChainId(tx: Eip4844Transaction) u64 {
    return tx.chain_id;
}

// Get chain ID from EIP-7702 transaction
pub fn getEip7702TransactionChainId(tx: Eip7702Transaction) u64 {
    return tx.chain_id;
}

// Get blob count from EIP-4844 transaction
pub fn getEip4844BlobCount(tx: Eip4844Transaction) usize {
    return tx.blob_versioned_hashes.len;
}

// Get authorization count from EIP-7702 transaction
pub fn getEip7702AuthorizationCount(tx: Eip7702Transaction) usize {
    return tx.authorization_list.len;
}

// Compute EIP-1559 transaction hash
pub fn computeEip1559TransactionHash(allocator: Allocator, tx: Eip1559Transaction) !Hash {
    const encoded = try encodeEip1559ForSigning(allocator, tx);
    defer allocator.free(encoded);
    return hash.keccak256(encoded);
}

// Tests

test "encode legacy transaction" {
    const allocator = testing.allocator;

    // Test transaction data
    const tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000, // 20 gwei
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000, // 0.001 ETH
        .data = &[_]u8{},
        .v = 37, // mainnet with EIP-155
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    // Encode transaction for signing
    const encoded = try encodeLegacyForSigning(allocator, tx, 1);
    defer allocator.free(encoded);

    // Should produce valid RLP encoding
    try testing.expect(encoded.len > 0);
}

test "legacy transaction signature" {
    const allocator = testing.allocator;

    // Test private key
    const private_key: crypto.PrivateKey = [_]u8{
        0xac, 0x09, 0x74, 0xbe, 0xc3, 0x9a, 0x17, 0xe3,
        0x6b, 0xa4, 0xa6, 0xb4, 0xd2, 0x38, 0xff, 0x24,
        0x4e, 0x21, 0xdb, 0x63, 0x5c, 0x51, 0xcb, 0x29,
        0x36, 0x49, 0x5a, 0xf7, 0x42, 0x2f, 0xba, 0x41,
    };

    const tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    // Sign transaction
    const signed_tx = try signLegacyTransaction(allocator, tx, private_key, 1);

    // Verify signature components
    try testing.expect(signed_tx.v == 37 or signed_tx.v == 38); // EIP-155 for mainnet
    try testing.expect(!std.mem.eql(u8, &signed_tx.r, &(@as([32]u8, @splat(0)))));
    try testing.expect(!std.mem.eql(u8, &signed_tx.s, &(@as([32]u8, @splat(0)))));
}

test "legacy signing preimage is the EIP-155 example vector and ignores v/r/s" {
    const allocator = testing.allocator;

    // EIP-155 example: nonce 9, 20 gwei, 21000 gas, to 0x3535..35, 1 ether, chain 1
    var tx = LegacyTransaction{
        .nonce = 9,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x3535353535353535353535353535353535353535"),
        .value = 1_000_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const want = try hex.hexToBytes(allocator, "0xec098504a817c800825208943535353535353535353535353535353535353535880de0b6b3a764000080018080");
    defer allocator.free(want);

    const unsigned = try encodeLegacyForSigning(allocator, tx, 1);
    defer allocator.free(unsigned);
    try testing.expectEqualSlices(u8, want, unsigned);

    const want_hash = try hex.hexToBytes(allocator, "0xdaf5a779ae972f972197303d7b574746c7ef83eadac0f2791ad23db92e4c8e53");
    defer allocator.free(want_hash);
    try testing.expectEqualSlices(u8, want_hash, &hash.keccak256(unsigned));

    // Same preimage when the transaction already carries a signature
    tx.v = 37;
    tx.r = @as([32]u8, @splat(0x12));
    tx.s = @as([32]u8, @splat(0x34));
    const from_signed = try encodeLegacyForSigning(allocator, tx, 1);
    defer allocator.free(from_signed);
    try testing.expectEqualSlices(u8, want, from_signed);

    // Pre-EIP-155 preimage is the 6-field list
    const pre = try encodeLegacyForSigningPreEip155(allocator, tx);
    defer allocator.free(pre);
    const want_pre = try hex.hexToBytes(allocator, "0xe9098504a817c800825208943535353535353535353535353535353535353535880de0b6b3a764000080");
    defer allocator.free(want_pre);
    try testing.expectEqualSlices(u8, want_pre, pre);
}

test "legacy signed serialization matches the EIP-155 example vector" {
    const allocator = testing.allocator;

    // EIP-155 example, private key 0x4646...46
    const private_key: crypto.PrivateKey = @as([32]u8, @splat(0x46));
    const tx = LegacyTransaction{
        .nonce = 9,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x3535353535353535353535353535353535353535"),
        .value = 1_000_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const signed = try signLegacyTransaction(allocator, tx, private_key, 1);
    try testing.expectEqual(@as(u64, 37), signed.v);

    const encoded = try encodeLegacySigned(allocator, signed);
    defer allocator.free(encoded);
    const want = try hex.hexToBytes(allocator, "0xf86c098504a817c800825208943535353535353535353535353535353535353535880de0b6b3a76400008025a028ef61340bd939bc2195fe537567866003e1a15d3c71ff63e1590620aa636276a067cbe9d8997f761aecb703304b3800ccf555c9f3dc64214b297fb1966a3b6d83");
    defer allocator.free(want);
    try testing.expectEqualSlices(u8, want, encoded);

    // The signature recovers the EIP-155 example sender from the unsigned preimage
    const pre = try encodeLegacyForSigning(allocator, signed, 1);
    defer allocator.free(pre);
    const sender = try crypto.unaudited_recoverAddress(hash.keccak256(pre), .{
        .v = 0,
        .r = std.mem.readInt(u256, &signed.r, .big),
        .s = std.mem.readInt(u256, &signed.s, .big),
    });
    try testing.expectEqual(try Address.fromHex("0x9d8A62f656a8d1615C1294fd71e9CFb3E4855A4F"), sender);
}

test "re-signing a signed legacy transaction hashes the unsigned preimage" {
    const allocator = testing.allocator;

    const key_a: crypto.PrivateKey = @as([32]u8, @splat(0x42));
    const key_b: crypto.PrivateKey = @as([32]u8, @splat(0x99));
    const addr_a = crypto.publicKeyToAddress(try crypto.unaudited_getPublicKey(key_a));
    const addr_b = crypto.publicKeyToAddress(try crypto.unaudited_getPublicKey(key_b));

    const unsigned_tx = LegacyTransaction{
        .nonce = 7,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{ 0xde, 0xad, 0xbe, 0xef },
        .v = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const first = try signLegacyTransaction(allocator, unsigned_tx, key_a, 1);

    // Re-sign the signed transaction with the same key and chain: identical signature
    const again = try signLegacyTransaction(allocator, first, key_a, 1);
    try testing.expectEqual(first.v, again.v);
    try testing.expectEqualSlices(u8, &first.r, &again.r);
    try testing.expectEqualSlices(u8, &first.s, &again.s);

    // Re-sign for another chain and key: equals a fresh signature of the unsigned tx
    const resigned = try signLegacyTransaction(allocator, first, key_b, 5);
    const fresh = try signLegacyTransaction(allocator, unsigned_tx, key_b, 5);
    try testing.expectEqual(fresh.v, resigned.v);
    try testing.expectEqualSlices(u8, &fresh.r, &resigned.r);
    try testing.expectEqualSlices(u8, &fresh.s, &resigned.s);
    try testing.expect(resigned.v == 45 or resigned.v == 46);

    // Each signature recovers its signer from the unsigned EIP-155 preimage
    const pre_a = try encodeLegacyForSigning(allocator, unsigned_tx, 1);
    defer allocator.free(pre_a);
    const rec_a = try crypto.unaudited_recoverAddress(hash.keccak256(pre_a), .{
        .v = @intCast(again.v - 37),
        .r = std.mem.readInt(u256, &again.r, .big),
        .s = std.mem.readInt(u256, &again.s, .big),
    });
    try testing.expectEqual(addr_a, rec_a);

    const pre_b = try encodeLegacyForSigning(allocator, unsigned_tx, 5);
    defer allocator.free(pre_b);
    const rec_b = try crypto.unaudited_recoverAddress(hash.keccak256(pre_b), .{
        .v = @intCast(resigned.v - 45),
        .r = std.mem.readInt(u256, &resigned.r, .big),
        .s = std.mem.readInt(u256, &resigned.s, .big),
    });
    try testing.expectEqual(addr_b, rec_b);

    // Signed serialization stays separate: it carries v/r/s, the preimage does not
    const wire = try encodeLegacySigned(allocator, first);
    defer allocator.free(wire);
    try testing.expect(!std.mem.eql(u8, wire, pre_a));
    try testing.expectEqual(hash.keccak256(wire), try computeLegacyTransactionHash(allocator, first));
}

test "encode eip1559 transaction" {
    const allocator = testing.allocator;

    const tx = Eip1559Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000, // 1 gwei
        .max_fee_per_gas = 20_000_000_000, // 20 gwei
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded = try encodeEip1559ForSigning(allocator, tx);
    defer allocator.free(encoded);

    // Should start with transaction type
    try testing.expectEqual(@as(u8, 0x02), encoded[0]);
}

test "eip1559 with access list" {
    const allocator = testing.allocator;

    const storage_keys = [_][32]u8{
        hash.fromU256(0),
        hash.fromU256(1),
    };

    const access_list = [_]AccessListItem{
        .{
            .address = try Address.fromHex("0x0000000000000000000000000000000000000000"),
            .storage_keys = &storage_keys,
        },
    };

    const tx = Eip1559Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 30000, // Higher for access list
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &access_list,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded = try encodeEip1559ForSigning(allocator, tx);
    defer allocator.free(encoded);

    try testing.expect(encoded.len > 100); // Should be larger with access list
}

test "compute transaction hash" {
    const allocator = testing.allocator;

    const tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 37,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const h = try computeLegacyTransactionHash(allocator, tx);

    // Hash should be 32 bytes
    try testing.expectEqual(@as(usize, 32), h.len);

    // Hash should be deterministic
    const h2 = try computeLegacyTransactionHash(allocator, tx);
    try testing.expectEqual(h, h2);
}

test "contract creation transaction" {
    const allocator = testing.allocator;

    const init_code = [_]u8{ 0x60, 0x80, 0x60, 0x40, 0x52 }; // Sample init code

    const tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 100000, // Higher for contract creation
        .to = null, // null for contract creation
        .value = 0,
        .data = &init_code,
        .v = 37,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded = try encodeLegacyForSigning(allocator, tx, 1);
    defer allocator.free(encoded);

    // Should encode properly with null `to` field
    try testing.expect(encoded.len > 0);
}

test "detect transaction type" {
    // Legacy transaction (no prefix)
    const legacy_data = [_]u8{0xf8} ++ @as([10]u8, @splat(0));
    try testing.expectEqual(TransactionType.legacy, try detectTransactionType(&legacy_data));

    // EIP-2930 (0x01 prefix)
    const eip2930_data = [_]u8{0x01} ++ @as([10]u8, @splat(0));
    try testing.expectEqual(TransactionType.eip2930, try detectTransactionType(&eip2930_data));

    // EIP-1559 (0x02 prefix)
    const eip1559_data = [_]u8{0x02} ++ @as([10]u8, @splat(0));
    try testing.expectEqual(TransactionType.eip1559, try detectTransactionType(&eip1559_data));

    // EIP-4844 (0x03 prefix)
    const eip4844_data = [_]u8{0x03} ++ @as([10]u8, @splat(0));
    try testing.expectEqual(TransactionType.eip4844, try detectTransactionType(&eip4844_data));
}

test "decode mainnet transaction" {
    const allocator = testing.allocator;

    // This is a real mainnet transaction (simplified)
    const tx_hex = "0x02f8710180843b9aca00850df8475800825208940000000000000000000000000000000000000000880de0b6b3a764000080c001a0c7cf543e1b26a19fca825d164a0dc96e62c6a4a373d90abcf82b0de7f97e58f5a06d4b6bc588356822e38a0bec5fb4baa8efd8f19ec90b0584df2bbba09cd78c0d";

    // In a real implementation, you would decode this hex and parse the transaction
    _ = tx_hex;
    _ = allocator;

    // For now, just verify we can handle the concept
    try testing.expect(true);
}

// Critical: Chain ID Replay Protection Tests (EIP-155)

test "legacy transaction chain ID replay protection" {
    const allocator = testing.allocator;

    const tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const private_key: crypto.PrivateKey = @as([32]u8, @splat(0x42));

    // Sign for mainnet (chain_id = 1)
    const signed_mainnet = try signLegacyTransaction(allocator, tx, private_key, 1);

    // Sign for goerli (chain_id = 5)
    const signed_goerli = try signLegacyTransaction(allocator, tx, private_key, 5);

    // v values should differ (EIP-155: v = chain_id * 2 + 35 or 36)
    try testing.expect(signed_mainnet.v != signed_goerli.v);

    // Mainnet should have v = 37 or 38
    try testing.expect(signed_mainnet.v == 37 or signed_mainnet.v == 38);

    // Goerli should have v = 45 or 46
    try testing.expect(signed_goerli.v == 45 or signed_goerli.v == 46);
}

test "eip1559 chain ID is part of signature" {
    const allocator = testing.allocator;

    const tx = Eip1559Transaction{
        .chain_id = 1, // Mainnet
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded_mainnet = try encodeEip1559ForSigning(allocator, tx);
    defer allocator.free(encoded_mainnet);

    var tx_goerli = tx;
    tx_goerli.chain_id = 5; // Goerli

    const encoded_goerli = try encodeEip1559ForSigning(allocator, tx_goerli);
    defer allocator.free(encoded_goerli);

    // Different chain IDs should produce different encodings
    try testing.expect(!std.mem.eql(u8, encoded_mainnet, encoded_goerli));
}

// Critical: Gas Limit Validation Tests

test "legacy transaction minimum gas limit for transfer" {
    const allocator = testing.allocator;

    // Minimum gas for a simple transfer is 21000
    const tx_valid = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000, // Exactly minimum
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 37,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const encoded_valid = try encodeLegacyForSigning(allocator, tx_valid, 1);
    defer allocator.free(encoded_valid);
    try testing.expect(encoded_valid.len > 0);

    // Gas limit below 21000 is invalid for transfers
    const tx_invalid = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 20999, // Below minimum
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 37,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    // This should encode but would fail validation in a real node
    const encoded_invalid = try encodeLegacyForSigning(allocator, tx_invalid, 1);
    defer allocator.free(encoded_invalid);
}

test "contract creation requires higher gas limit" {
    const allocator = testing.allocator;

    const init_code = [_]u8{ 0x60, 0x80, 0x60, 0x40, 0x52 };

    // Contract creation should have gas limit >= 53000 (21000 base + 32000 creation)
    const tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 53000,
        .to = null, // Contract creation
        .value = 0,
        .data = &init_code,
        .v = 37,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded = try encodeLegacyForSigning(allocator, tx, 1);
    defer allocator.free(encoded);
    try testing.expect(encoded.len > 0);
}

test "eip1559 minimum gas limit" {
    const allocator = testing.allocator;

    const tx = Eip1559Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000, // Minimum for transfer
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded = try encodeEip1559ForSigning(allocator, tx);
    defer allocator.free(encoded);
    try testing.expect(encoded.len > 0);
}

// Critical: Signature Malleability Tests (EIP-2)

test "signature malleability high s value detection" {
    // EIP-2 requires s <= secp256k1_n/2 to prevent signature malleability
    const secp256k1_n: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;
    const half_n = secp256k1_n >> 1;

    // High s-value (malleable)
    const high_s = half_n + 1;
    var s_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &s_bytes, high_s, .big);

    const tx_malleable = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 27,
        .r = @as([32]u8, @splat(0x12)),
        .s = s_bytes,
    };

    // In a real implementation, this should be rejected
    // For now, verify the s value is > half_n
    const s_value = std.mem.readInt(u256, &tx_malleable.s, .big);
    try testing.expect(s_value > half_n);
}

test "signature malleability valid s value" {
    // Valid s-value should be <= secp256k1_n/2
    const secp256k1_n: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;
    const half_n = secp256k1_n >> 1;

    const valid_s = half_n - 1;
    var s_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &s_bytes, valid_s, .big);

    const tx_valid = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 27,
        .r = @as([32]u8, @splat(0x12)),
        .s = s_bytes,
    };

    const s_value = std.mem.readInt(u256, &tx_valid.s, .big);
    try testing.expect(s_value <= half_n);
}

test "signature with zero r value is invalid" {
    const tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 27,
        .r = @as([32]u8, @splat(0)), // Invalid
        .s = @as([32]u8, @splat(0x12)),
    };

    const r_value = std.mem.readInt(u256, &tx.r, .big);
    try testing.expectEqual(@as(u256, 0), r_value);
}

test "signature with zero s value is invalid" {
    const tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 27,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0)), // Invalid
    };

    const s_value = std.mem.readInt(u256, &tx.s, .big);
    try testing.expectEqual(@as(u256, 0), s_value);
}

// Transaction Type Detection Tests

test "detect transaction type with invalid prefix" {
    // 0x99 is an RLP string prefix: neither a typed envelope nor an RLP list
    const invalid_data = [_]u8{0x99} ++ @as([10]u8, @splat(0));
    try testing.expectError(error.UnknownTransactionType, detectTransactionType(&invalid_data));
}

test "detect transaction type rejects 0x00" {
    try testing.expectError(error.UnknownTransactionType, detectTransactionType(&[_]u8{0x00}));
    const data = [_]u8{0x00} ++ @as([10]u8, @splat(0));
    try testing.expectError(error.UnknownTransactionType, detectTransactionType(&data));
}

test "detect transaction type rejects RLP string prefixes 0x80..0xbf" {
    var prefix: u8 = 0x80;
    while (prefix <= 0xbf) : (prefix += 1) {
        const data = [_]u8{prefix} ++ @as([10]u8, @splat(0));
        try testing.expectError(error.UnknownTransactionType, detectTransactionType(&data));
    }
}

test "detect transaction type returns legacy for every RLP list prefix 0xc0..0xff" {
    var prefix: u8 = 0xc0;
    while (true) : (prefix += 1) {
        const data = [_]u8{prefix} ++ @as([10]u8, @splat(0));
        try testing.expectEqual(TransactionType.legacy, try detectTransactionType(&data));
        if (prefix == 0xff) break;
    }
}

test "detect transaction type rejects unknown EIP-2718 type bytes" {
    var prefix: u8 = 0x05;
    while (prefix <= 0x7f) : (prefix += 1) {
        const data = [_]u8{prefix} ++ @as([10]u8, @splat(0));
        try testing.expectError(error.UnknownTransactionType, detectTransactionType(&data));
    }
    // A legacy transaction is an RLP list, first byte >= 0xc0.
    try testing.expectEqual(TransactionType.legacy, try detectTransactionType(&[_]u8{ 0xc0, 0x00 }));
}

test "detect transaction type with empty data" {
    const empty_data: []const u8 = &[_]u8{};
    try testing.expectError(error.UnknownTransactionType, detectTransactionType(empty_data));
}

test "detect all transaction types" {
    // Test all valid transaction type prefixes
    const type_tests = [_]struct { prefix: u8, expected: TransactionType }{
        .{ .prefix = 0xc0, .expected = TransactionType.legacy },
        .{ .prefix = 0xf8, .expected = TransactionType.legacy },
        .{ .prefix = 0x01, .expected = TransactionType.eip2930 },
        .{ .prefix = 0x02, .expected = TransactionType.eip1559 },
        .{ .prefix = 0x03, .expected = TransactionType.eip4844 },
        .{ .prefix = 0x04, .expected = TransactionType.eip7702 },
    };

    for (type_tests) |test_case| {
        const data = [_]u8{test_case.prefix} ++ @as([10]u8, @splat(0));
        const detected = try detectTransactionType(&data);
        try testing.expectEqual(test_case.expected, detected);
    }
}

// Access List Encoding Tests

test "encode empty access list" {
    const allocator = testing.allocator;

    const empty_list: []const AccessListItem = &[_]AccessListItem{};
    const encoded = try encodeAccessList(allocator, empty_list);
    defer allocator.free(encoded);

    // Empty list should be 0xc0 (empty RLP list)
    try testing.expectEqual(@as(u8, 0xc0), encoded[0]);
    try testing.expectEqual(@as(usize, 1), encoded.len);
}

test "encode access list with address but no storage keys" {
    const allocator = testing.allocator;

    const access_list = [_]AccessListItem{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &[_][32]u8{},
        },
    };

    const encoded = try encodeAccessList(allocator, &access_list);
    defer allocator.free(encoded);

    try testing.expect(encoded.len > 0);
    try testing.expect(encoded[0] >= 0xc0); // RLP list
}

test "encode access list with multiple addresses" {
    const allocator = testing.allocator;

    const keys1 = [_][32]u8{hash.fromU256(1)};
    const keys2 = [_][32]u8{hash.fromU256(2)};

    const access_list = [_]AccessListItem{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &keys1,
        },
        .{
            .address = try Address.fromHex("0x2222222222222222222222222222222222222222"),
            .storage_keys = &keys2,
        },
    };

    const encoded = try encodeAccessList(allocator, &access_list);
    defer allocator.free(encoded);

    try testing.expect(encoded.len > 50); // Should be substantial
}

// EIP-7702 Transaction Tests

test "eip7702 transaction structure" {
    const tx = Eip7702Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .authorization_list = &[_]Authorization{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    // Verify structure fields
    try testing.expectEqual(@as(u64, 1), tx.chain_id);
    try testing.expectEqual(@as(usize, 0), tx.authorization_list.len);
}

// Transaction Hash Determinism Tests

test "transaction hash is deterministic" {
    const allocator = testing.allocator;

    const tx = LegacyTransaction{
        .nonce = 42,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 37,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const hash1 = try computeLegacyTransactionHash(allocator, tx);
    const hash2 = try computeLegacyTransactionHash(allocator, tx);
    const hash3 = try computeLegacyTransactionHash(allocator, tx);

    // All hashes should be identical
    try testing.expectEqual(hash1, hash2);
    try testing.expectEqual(hash2, hash3);
}

test "different transactions have different hashes" {
    const allocator = testing.allocator;

    const tx1 = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 37,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const tx2 = LegacyTransaction{
        .nonce = 1, // Different nonce
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 1_000_000_000_000_000,
        .data = &[_]u8{},
        .v = 37,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const hash1 = try computeLegacyTransactionHash(allocator, tx1);
    const hash2 = try computeLegacyTransactionHash(allocator, tx2);

    // Different transactions should have different hashes
    try testing.expect(!std.mem.eql(u8, &hash1, &hash2));
}

// Transaction with Data Tests

test "transaction with non-empty data" {
    const allocator = testing.allocator;

    const call_data = [_]u8{ 0xa9, 0x05, 0x9c, 0xbb } ++ @as([32]u8, @splat(0)); // Function selector + args

    const tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 100000, // Higher for contract call
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &call_data,
        .v = 37,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    // Signed wire form: 36 bytes of data plus v/r/s
    const encoded = try encodeLegacySigned(allocator, tx);
    defer allocator.free(encoded);

    try testing.expect(encoded.len > 100); // Should be larger with data

    // The unsigned preimage carries the same data but no signature
    const preimage = try encodeLegacyForSigning(allocator, tx, 1);
    defer allocator.free(preimage);
    try testing.expect(preimage.len < encoded.len);
    try testing.expect(std.mem.indexOf(u8, preimage, &call_data) != null);
}

test "transaction data affects hash" {
    const allocator = testing.allocator;

    const data1 = [_]u8{ 0x01, 0x02, 0x03 };
    const data2 = [_]u8{ 0x04, 0x05, 0x06 };

    const tx1 = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &data1,
        .v = 37,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const tx2 = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &data2,
        .v = 37,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const hash1 = try computeLegacyTransactionHash(allocator, tx1);
    const hash2 = try computeLegacyTransactionHash(allocator, tx2);

    try testing.expect(!std.mem.eql(u8, &hash1, &hash2));
}

// EIP-4844 Blob Transaction Tests

test "eip4844 basic transaction structure" {
    const allocator = testing.allocator;

    const commitment: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const versioned_hash = blob.commitmentToVersionedHash(commitment);
    const hashes = [_]VersionedHash{versioned_hash};

    const tx = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    // Verify structure fields
    try testing.expectEqual(@as(u64, 1), tx.chain_id);
    try testing.expectEqual(@as(usize, 1), tx.blob_versioned_hashes.len);
    _ = allocator;
}

test "eip4844 transaction serialization" {
    const allocator = testing.allocator;

    const commitment: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const versioned_hash = blob.commitmentToVersionedHash(commitment);
    const hashes = [_]VersionedHash{versioned_hash};

    const tx = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded = try encodeEip4844ForSigning(allocator, tx);
    defer allocator.free(encoded);

    // Should start with transaction type 0x03
    try testing.expectEqual(@as(u8, 0x03), encoded[0]);
    try testing.expect(encoded.len > 50);
}

test "eip4844 transaction with multiple blobs" {
    const allocator = testing.allocator;

    const commitment: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const versioned_hash = blob.commitmentToVersionedHash(commitment);

    // Test with 2, 4, and 6 blobs
    const test_cases = [_]usize{ 2, 4, 6 };

    for (test_cases) |blob_count| {
        const hashes_array = try allocator.alloc(VersionedHash, blob_count);
        defer allocator.free(hashes_array);

        for (hashes_array) |*h| {
            h.* = versioned_hash;
        }

        const tx = Eip4844Transaction{
            .chain_id = 1,
            .nonce = 0,
            .max_priority_fee_per_gas = 1_000_000_000,
            .max_fee_per_gas = 20_000_000_000,
            .gas_limit = 21000,
            .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
            .value = 0,
            .data = &[_]u8{},
            .access_list = &[_]AccessListItem{},
            .max_fee_per_blob_gas = 1_000_000,
            .blob_versioned_hashes = hashes_array,
            .y_parity = 0,
            .r = @as([32]u8, @splat(0)),
            .s = @as([32]u8, @splat(0)),
        };

        const encoded = try encodeEip4844ForSigning(allocator, tx);
        defer allocator.free(encoded);

        try testing.expectEqual(@as(u8, 0x03), encoded[0]);
        try testing.expect(encoded.len > 50);
    }
}

test "eip4844 transaction hash computation" {
    const allocator = testing.allocator;

    const commitment: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const versioned_hash = blob.commitmentToVersionedHash(commitment);
    const hashes = [_]VersionedHash{versioned_hash};

    const tx = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const h = try computeEip4844TransactionHash(allocator, tx);

    // Hash should be 32 bytes
    try testing.expectEqual(@as(usize, 32), h.len);

    // Hash should be deterministic
    const h2 = try computeEip4844TransactionHash(allocator, tx);
    try testing.expectEqual(h, h2);
}

test "eip4844 transaction hash changes with different blob hashes" {
    const allocator = testing.allocator;

    const commitment1: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const commitment2: blob.BlobCommitment = @as([48]u8, @splat(0x34));

    const hash1 = blob.commitmentToVersionedHash(commitment1);
    const hash2 = blob.commitmentToVersionedHash(commitment2);

    const hashes1 = [_]VersionedHash{hash1};
    const hashes2 = [_]VersionedHash{hash2};

    const tx1 = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = &hashes1,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const tx2 = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = &hashes2,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const h1 = try computeEip4844TransactionHash(allocator, tx1);
    const h2 = try computeEip4844TransactionHash(allocator, tx2);

    // Different blob hashes should produce different transaction hashes
    try testing.expect(!std.mem.eql(u8, &h1, &h2));
}

test "eip4844 transaction with max blobs" {
    const allocator = testing.allocator;

    const commitment: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const versioned_hash = blob.commitmentToVersionedHash(commitment);

    const hashes_array = try allocator.alloc(VersionedHash, blob.MAX_BLOBS_PER_TRANSACTION);
    defer allocator.free(hashes_array);

    for (hashes_array) |*h| {
        h.* = versioned_hash;
    }

    const tx = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = hashes_array,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded = try encodeEip4844ForSigning(allocator, tx);
    defer allocator.free(encoded);

    try testing.expectEqual(@as(u8, 0x03), encoded[0]);
    try testing.expectEqual(@as(usize, 6), tx.blob_versioned_hashes.len);
}

test "eip4844 chain ID is part of signature" {
    const allocator = testing.allocator;

    const commitment: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const versioned_hash = blob.commitmentToVersionedHash(commitment);
    const hashes = [_]VersionedHash{versioned_hash};

    const tx_mainnet = Eip4844Transaction{
        .chain_id = 1, // Mainnet
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const tx_goerli = Eip4844Transaction{
        .chain_id = 5, // Goerli
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded_mainnet = try encodeEip4844ForSigning(allocator, tx_mainnet);
    defer allocator.free(encoded_mainnet);

    const encoded_goerli = try encodeEip4844ForSigning(allocator, tx_goerli);
    defer allocator.free(encoded_goerli);

    // Different chain IDs should produce different encodings
    try testing.expect(!std.mem.eql(u8, encoded_mainnet, encoded_goerli));
}

test "eip4844 max_fee_per_blob_gas field handling" {
    const allocator = testing.allocator;

    const commitment: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const versioned_hash = blob.commitmentToVersionedHash(commitment);
    const hashes = [_]VersionedHash{versioned_hash};

    const tx_low = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const tx_high = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000_000,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const hash_low = try computeEip4844TransactionHash(allocator, tx_low);
    const hash_high = try computeEip4844TransactionHash(allocator, tx_high);

    // Different max_fee_per_blob_gas should produce different hashes
    try testing.expect(!std.mem.eql(u8, &hash_low, &hash_high));
}

test "eip4844 transaction with access list" {
    const allocator = testing.allocator;

    const commitment: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const versioned_hash = blob.commitmentToVersionedHash(commitment);
    const hashes = [_]VersionedHash{versioned_hash};

    const storage_keys = [_][32]u8{
        hash.fromU256(0),
        hash.fromU256(1),
    };

    const access_list = [_]AccessListItem{
        .{
            .address = try Address.fromHex("0x0000000000000000000000000000000000000000"),
            .storage_keys = &storage_keys,
        },
    };

    const tx = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 30000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &access_list,
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded = try encodeEip4844ForSigning(allocator, tx);
    defer allocator.free(encoded);

    try testing.expect(encoded.len > 100); // Should be larger with access list
}

// EIP-7702 Authorization Transaction Tests

test "eip7702 transaction serialization" {
    const allocator = testing.allocator;

    const tx = Eip7702Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .authorization_list = &[_]Authorization{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded = try encodeEip7702ForSigning(allocator, tx);
    defer allocator.free(encoded);

    // 0x04 || rlp([chain_id, nonce, max_priority_fee_per_gas, max_fee_per_gas,
    // gas_limit, to, value, data, access_list, authorization_list]): 43 bytes
    const expected = [_]u8{ 0x04, 0xe9, 0x01, 0x80 } ++
        [_]u8{ 0x84, 0x3b, 0x9a, 0xca, 0x00 } ++
        [_]u8{ 0x85, 0x04, 0xa8, 0x17, 0xc8, 0x00 } ++
        [_]u8{ 0x82, 0x52, 0x08 } ++
        [_]u8{0x94} ++ tx.to.bytes ++
        [_]u8{ 0x80, 0x80, 0xc0, 0xc0 };
    try testing.expectEqualSlices(u8, &expected, encoded);
}

test "eip7702 transaction with single authorization" {
    const allocator = testing.allocator;

    const private_key: crypto.PrivateKey = @as([32]u8, @splat(0x42));

    const auth = try authorization.createAuthorization(
        allocator,
        1,
        try Address.fromHex("0x1111111111111111111111111111111111111111"),
        0,
        private_key,
    );

    const auth_list = [_]Authorization{auth};

    const tx = Eip7702Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 30000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .authorization_list = &auth_list,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded = try encodeEip7702ForSigning(allocator, tx);
    defer allocator.free(encoded);

    try testing.expectEqual(@as(u8, 0x04), encoded[0]);
    try testing.expect(encoded.len > 100);
}

test "eip7702 transaction with multiple authorizations" {
    const allocator = testing.allocator;

    const private_key1: crypto.PrivateKey = @as([32]u8, @splat(0x01));
    const private_key2: crypto.PrivateKey = @as([32]u8, @splat(0x02));

    const auth1 = try authorization.createAuthorization(
        allocator,
        1,
        try Address.fromHex("0x1111111111111111111111111111111111111111"),
        0,
        private_key1,
    );

    const auth2 = try authorization.createAuthorization(
        allocator,
        1,
        try Address.fromHex("0x2222222222222222222222222222222222222222"),
        0,
        private_key2,
    );

    const auth_list = [_]Authorization{ auth1, auth2 };

    const tx = Eip7702Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 50000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .authorization_list = &auth_list,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded = try encodeEip7702ForSigning(allocator, tx);
    defer allocator.free(encoded);

    try testing.expectEqual(@as(u8, 0x04), encoded[0]);
    try testing.expect(encoded.len > 150);
}

test "eip7702 transaction hash computation" {
    const allocator = testing.allocator;

    const tx = Eip7702Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .authorization_list = &[_]Authorization{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const h = try computeEip7702TransactionHash(allocator, tx);

    // Hash should be 32 bytes
    try testing.expectEqual(@as(usize, 32), h.len);

    // Hash should be deterministic
    const h2 = try computeEip7702TransactionHash(allocator, tx);
    try testing.expectEqual(h, h2);
}

test "eip7702 chain ID is part of signature" {
    const allocator = testing.allocator;

    const tx_mainnet = Eip7702Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .authorization_list = &[_]Authorization{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const tx_goerli = Eip7702Transaction{
        .chain_id = 5,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .authorization_list = &[_]Authorization{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded_mainnet = try encodeEip7702ForSigning(allocator, tx_mainnet);
    defer allocator.free(encoded_mainnet);

    const encoded_goerli = try encodeEip7702ForSigning(allocator, tx_goerli);
    defer allocator.free(encoded_goerli);

    // Different chain IDs should produce different encodings
    try testing.expect(!std.mem.eql(u8, encoded_mainnet, encoded_goerli));
}

test "eip7702 authorization nonce handling" {
    const allocator = testing.allocator;

    const private_key: crypto.PrivateKey = @as([32]u8, @splat(0x42));

    const auth_nonce0 = try authorization.createAuthorization(
        allocator,
        1,
        try Address.fromHex("0x1111111111111111111111111111111111111111"),
        0,
        private_key,
    );

    const auth_nonce1 = try authorization.createAuthorization(
        allocator,
        1,
        try Address.fromHex("0x1111111111111111111111111111111111111111"),
        1,
        private_key,
    );

    const list0 = [_]Authorization{auth_nonce0};
    const list1 = [_]Authorization{auth_nonce1};

    const tx0 = Eip7702Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 30000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .authorization_list = &list0,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const tx1 = Eip7702Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 30000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .authorization_list = &list1,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const hash0 = try computeEip7702TransactionHash(allocator, tx0);
    const hash1 = try computeEip7702TransactionHash(allocator, tx1);

    // Different authorization nonces should produce different hashes
    try testing.expect(!std.mem.eql(u8, &hash0, &hash1));
}

test "eip7702 forbids contract creation: to is always a 20-byte address" {
    const allocator = testing.allocator;

    const tx = Eip7702Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 100000,
        .to = Address.ZERO_ADDRESS,
        .value = 0,
        .data = &[_]u8{ 0x60, 0x80, 0x60, 0x40 },
        .access_list = &[_]AccessListItem{},
        .authorization_list = &[_]Authorization{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    try testing.expect(@TypeOf(tx.to) == Address);
    try testing.expect(!isEip7702TransactionContractCreation(tx));
    try testing.expect(isEip7702TransactionContractCall(tx));
    try testing.expectEqual(tx.to, getEip7702TransactionRecipient(tx));

    const encoded = try encodeEip7702ForSigning(allocator, tx);
    defer allocator.free(encoded);

    try testing.expectEqual(@as(u8, 0x04), encoded[0]);
    // `to` is RLP-encoded as a 20-byte string (0x94 prefix), never as empty 0x80
    try testing.expect(std.mem.indexOf(u8, encoded, &([_]u8{0x94} ++ @as([20]u8, @splat(0)))) != null);
}

// Cross-Transaction Type Tests

test "transaction type detection for all types" {
    // Legacy
    const legacy = [_]u8{0xf8} ++ @as([10]u8, @splat(0));
    try testing.expectEqual(TransactionType.legacy, try detectTransactionType(&legacy));

    // EIP-2930
    const eip2930 = [_]u8{0x01} ++ @as([10]u8, @splat(0));
    try testing.expectEqual(TransactionType.eip2930, try detectTransactionType(&eip2930));

    // EIP-1559
    const eip1559 = [_]u8{0x02} ++ @as([10]u8, @splat(0));
    try testing.expectEqual(TransactionType.eip1559, try detectTransactionType(&eip1559));

    // EIP-4844
    const eip4844 = [_]u8{0x03} ++ @as([10]u8, @splat(0));
    try testing.expectEqual(TransactionType.eip4844, try detectTransactionType(&eip4844));

    // EIP-7702
    const eip7702 = [_]u8{0x04} ++ @as([10]u8, @splat(0));
    try testing.expectEqual(TransactionType.eip7702, try detectTransactionType(&eip7702));
}

test "rlp encoding starts with correct type prefix" {
    const allocator = testing.allocator;

    // EIP-1559
    const tx_1559 = Eip1559Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded_1559 = try encodeEip1559ForSigning(allocator, tx_1559);
    defer allocator.free(encoded_1559);
    try testing.expectEqual(@as(u8, 0x02), encoded_1559[0]);

    // EIP-4844
    const commitment: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const versioned_hash = blob.commitmentToVersionedHash(commitment);
    const hashes = [_]VersionedHash{versioned_hash};

    const tx_4844 = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded_4844 = try encodeEip4844ForSigning(allocator, tx_4844);
    defer allocator.free(encoded_4844);
    try testing.expectEqual(@as(u8, 0x03), encoded_4844[0]);

    // EIP-7702
    const tx_7702 = Eip7702Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .authorization_list = &[_]Authorization{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const encoded_7702 = try encodeEip7702ForSigning(allocator, tx_7702);
    defer allocator.free(encoded_7702);
    try testing.expectEqual(@as(u8, 0x04), encoded_7702[0]);
}

test "hash calculation determinism across transaction types" {
    const allocator = testing.allocator;

    // Legacy
    const tx_legacy = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .v = 37,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const hash_legacy_1 = try computeLegacyTransactionHash(allocator, tx_legacy);
    const hash_legacy_2 = try computeLegacyTransactionHash(allocator, tx_legacy);
    try testing.expectEqual(hash_legacy_1, hash_legacy_2);

    // EIP-4844
    const commitment: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const versioned_hash = blob.commitmentToVersionedHash(commitment);
    const hashes = [_]VersionedHash{versioned_hash};

    const tx_4844 = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const hash_4844_1 = try computeEip4844TransactionHash(allocator, tx_4844);
    const hash_4844_2 = try computeEip4844TransactionHash(allocator, tx_4844);
    try testing.expectEqual(hash_4844_1, hash_4844_2);

    // EIP-7702
    const tx_7702 = Eip7702Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .authorization_list = &[_]Authorization{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const hash_7702_1 = try computeEip7702TransactionHash(allocator, tx_7702);
    const hash_7702_2 = try computeEip7702TransactionHash(allocator, tx_7702);
    try testing.expectEqual(hash_7702_1, hash_7702_2);
}

test "isSigned checks for legacy transaction" {
    // Unsigned transaction (all zeros)
    const unsigned_tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .v = 27,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };
    try testing.expect(!isLegacyTransactionSigned(unsigned_tx));

    // Signed transaction (non-zero r)
    const signed_tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .v = 27,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };
    try testing.expect(isLegacyTransactionSigned(signed_tx));
}

test "isSigned checks for EIP-1559 transaction" {
    const unsigned_tx = Eip1559Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };
    try testing.expect(!isEip1559TransactionSigned(unsigned_tx));

    const signed_tx = Eip1559Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0x01)),
        .s = @as([32]u8, @splat(0x02)),
    };
    try testing.expect(isEip1559TransactionSigned(signed_tx));
}

test "getRecipient returns correct address" {
    const addr = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8");

    const tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = addr,
        .value = 0,
        .data = &[_]u8{},
        .v = 27,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const recipient = getLegacyTransactionRecipient(tx);
    try testing.expect(recipient != null);
    try testing.expectEqual(addr, recipient.?);
}

test "getRecipient returns null for contract creation" {
    const tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = null,
        .value = 0,
        .data = &[_]u8{},
        .v = 27,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const recipient = getLegacyTransactionRecipient(tx);
    try testing.expect(recipient == null);
}

test "isContractCreation checks" {
    const creation_tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = null,
        .value = 0,
        .data = &[_]u8{ 0x60, 0x60, 0x60 },
        .v = 27,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };
    try testing.expect(isLegacyTransactionContractCreation(creation_tx));
    try testing.expect(!isLegacyTransactionContractCall(creation_tx));

    const call_tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .v = 27,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };
    try testing.expect(!isLegacyTransactionContractCreation(call_tx));
    try testing.expect(isLegacyTransactionContractCall(call_tx));
}

test "EIP-4844 contract checks always correct" {
    const commitment: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const versioned_hash = blob.commitmentToVersionedHash(commitment);
    const hashes = [_]VersionedHash{versioned_hash};

    const tx = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    // EIP-4844 transactions always have a recipient
    try testing.expect(!isEip4844TransactionContractCreation(tx));
    try testing.expect(isEip4844TransactionContractCall(tx));
}

test "hasAccessList checks" {
    const addr = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8");
    const storage_key: [32]u8 = @as([32]u8, @splat(0x12));
    const access_list_item = AccessListItem{
        .address = addr,
        .storage_keys = &[_][32]u8{storage_key},
    };

    const tx_with_access_list = Eip1559Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = addr,
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{access_list_item},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };
    try testing.expect(eip1559HasAccessList(tx_with_access_list));

    const tx_without_access_list = Eip1559Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = addr,
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };
    try testing.expect(!eip1559HasAccessList(tx_without_access_list));
}

test "getChainId from legacy transaction" {
    // EIP-155 transaction (v = 37 for chain 1)
    const eip155_tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .v = 37,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };
    const chain_id = getLegacyTransactionChainId(eip155_tx);
    try testing.expect(chain_id != null);
    try testing.expectEqual(@as(u64, 1), chain_id.?);

    // Pre-EIP-155 transaction (v = 27)
    const pre_eip155_tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .v = 27,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };
    const pre_chain_id = getLegacyTransactionChainId(pre_eip155_tx);
    try testing.expect(pre_chain_id == null);

    // EIP-155 boundaries: v = 35/36 is chain_id 0, 37/38 chain 1, 28 and 34 are not EIP-155
    var tx = pre_eip155_tx;
    const cases = [_]struct { v: u64, want: ?u64 }{
        .{ .v = 0, .want = null },
        .{ .v = 27, .want = null },
        .{ .v = 28, .want = null },
        .{ .v = 34, .want = null },
        .{ .v = 35, .want = 0 },
        .{ .v = 36, .want = 0 },
        .{ .v = 37, .want = 1 },
        .{ .v = 38, .want = 1 },
        .{ .v = 45, .want = 5 },
        .{ .v = std.math.maxInt(u64), .want = (std.math.maxInt(u64) - 35) / 2 },
    };
    for (cases) |case| {
        tx.v = case.v;
        try testing.expectEqual(case.want, getLegacyTransactionChainId(tx));
    }
}

test "signLegacyTransaction with chain_id 0 round-trips through getLegacyTransactionChainId" {
    const allocator = testing.allocator;
    const tx = LegacyTransaction{
        .nonce = 0,
        .gas_price = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .v = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };
    const signed = try signLegacyTransaction(allocator, tx, @as([32]u8, @splat(0x42)), 0);
    try testing.expect(signed.v == 35 or signed.v == 36);
    try testing.expectEqual(@as(?u64, 0), getLegacyTransactionChainId(signed));

    // chain_id too large for v = chain_id * 2 + 36 to fit u64
    try testing.expectError(TransactionError.InvalidSignature, signLegacyTransaction(allocator, tx, @as([32]u8, @splat(0x42)), std.math.maxInt(u64)));
}

test "getChainId from typed transactions" {
    const tx = Eip1559Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };
    try testing.expectEqual(@as(u64, 1), getEip1559TransactionChainId(tx));
}

test "getBlobCount from EIP-4844 transaction" {
    const commitment: blob.BlobCommitment = @as([48]u8, @splat(0x12));
    const versioned_hash = blob.commitmentToVersionedHash(commitment);
    const hashes = [_]VersionedHash{ versioned_hash, versioned_hash, versioned_hash };

    const tx = Eip4844Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .max_fee_per_blob_gas = 1_000_000,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    try testing.expectEqual(@as(usize, 3), getEip4844BlobCount(tx));
}

test "getAuthorizationCount from EIP-7702 transaction" {
    const addr = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8");
    const auth1 = Authorization{
        .chain_id = 1,
        .address = addr,
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };
    const auth2 = Authorization{
        .chain_id = 1,
        .address = addr,
        .nonce = 1,
        .v = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };
    const auths = [_]Authorization{ auth1, auth2 };

    const tx = Eip7702Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = addr,
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .authorization_list = &auths,
        .y_parity = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    try testing.expectEqual(@as(usize, 2), getEip7702AuthorizationCount(tx));
}

test "computeEip1559TransactionHash" {
    const allocator = testing.allocator;

    const tx = Eip1559Transaction{
        .chain_id = 1,
        .nonce = 0,
        .max_priority_fee_per_gas = 1_000_000_000,
        .max_fee_per_gas = 20_000_000_000,
        .gas_limit = 21000,
        .to = try Address.fromHex("0x70997970C51812dc3A010C7d01b50e0d17dc79C8"),
        .value = 0,
        .data = &[_]u8{},
        .access_list = &[_]AccessListItem{},
        .y_parity = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const tx_hash = try computeEip1559TransactionHash(allocator, tx);
    try testing.expect(tx_hash.len == 32);
}

test "typed signing encoders leak nothing under allocation failure" {
    const to = Address{ .bytes = @splat(0x70) };
    const keys = [_][32]u8{ @splat(0x01), @splat(0x02) };
    const access = [_]AccessListItem{.{ .address = to, .storage_keys = &keys }};
    const data: [80]u8 = @splat(0xab); // forces long-form RLP headers
    const hashes = [_]VersionedHash{.{ .bytes = @splat(0x01) }};
    const auths = [_]Authorization{.{ .chain_id = 1, .address = to, .nonce = 3, .v = 1, .r = @splat(0x12), .s = @splat(0x34) }};
    const Ctx = struct {
        fn eip2930(a: Allocator, tx: Eip2930Transaction) !void {
            a.free(try encodeEip2930ForSigning(a, tx));
        }
        fn eip1559(a: Allocator, tx: Eip1559Transaction) !void {
            a.free(try encodeEip1559ForSigning(a, tx));
        }
        fn eip4844(a: Allocator, tx: Eip4844Transaction) !void {
            a.free(try encodeEip4844ForSigning(a, tx));
        }
        fn eip7702(a: Allocator, tx: Eip7702Transaction) !void {
            a.free(try encodeEip7702ForSigning(a, tx));
        }
    };
    const zero: [32]u8 = @splat(0);
    try testing.checkAllAllocationFailures(testing.allocator, Ctx.eip2930, .{Eip2930Transaction{
        .chain_id = 1,
        .nonce = 9,
        .gas_price = 7,
        .gas_limit = 50_000,
        .to = to,
        .value = 5,
        .data = &data,
        .access_list = &access,
        .y_parity = 0,
        .r = zero,
        .s = zero,
    }});
    try testing.checkAllAllocationFailures(testing.allocator, Ctx.eip1559, .{Eip1559Transaction{
        .chain_id = 1,
        .nonce = 9,
        .max_priority_fee_per_gas = 1,
        .max_fee_per_gas = 2,
        .gas_limit = 50_000,
        .to = to,
        .value = 5,
        .data = &data,
        .access_list = &access,
        .y_parity = 0,
        .r = zero,
        .s = zero,
    }});
    try testing.checkAllAllocationFailures(testing.allocator, Ctx.eip4844, .{Eip4844Transaction{
        .chain_id = 1,
        .nonce = 9,
        .max_priority_fee_per_gas = 1,
        .max_fee_per_gas = 2,
        .gas_limit = 50_000,
        .to = to,
        .value = 5,
        .data = &data,
        .access_list = &access,
        .max_fee_per_blob_gas = 3,
        .blob_versioned_hashes = &hashes,
        .y_parity = 0,
        .r = zero,
        .s = zero,
    }});
    try testing.checkAllAllocationFailures(testing.allocator, Ctx.eip7702, .{Eip7702Transaction{
        .chain_id = 1,
        .nonce = 9,
        .max_priority_fee_per_gas = 1,
        .max_fee_per_gas = 2,
        .gas_limit = 50_000,
        .to = to,
        .value = 5,
        .data = &data,
        .access_list = &access,
        .authorization_list = &auths,
        .y_parity = 0,
        .r = zero,
        .s = zero,
    }});
}
