const std = @import("std");
const testing = std.testing;
const address = @import("../Address/address.zig");
const crypto_pkg = @import("crypto");
const hash = crypto_pkg.Hash;
const crypto = crypto_pkg.Crypto;
const rlp = @import("../Rlp/Rlp.zig");
const Address = address.Address;
const Hash = hash.Hash;
const Allocator = std.mem.Allocator;

fn trimLeadingZeros(bytes: []const u8) []const u8 {
    var i: usize = 0;
    while (i < bytes.len and bytes[i] == 0) : (i += 1) {}
    return bytes[i..];
}

// EIP-7702 Authorization List

// Authorization error types
pub const AuthorizationError = error{
    InvalidChainId,
    ZeroAddress,
    InvalidSignature,
    OutOfMemory,
};

// Authorization structure
pub const Authorization = struct {
    /// EIP-7702 chain_id is a uint256 on the wire. 0 is the wildcard.
    /// RLP: 0 encodes as the empty string (0x80), non-zero as minimal
    /// big-endian bytes (up to 32).
    chain_id: u256,
    address: Address,
    nonce: u64,
    v: u64,
    r: [32]u8,
    s: [32]u8,

    pub fn authority(self: *const Authorization) !Address {
        // EIP-7702: y_parity is 0 or 1 (never 27/28)
        if (self.v > 1) {
            return AuthorizationError.InvalidSignature;
        }
        // Recover the authority (signer) from the authorization
        const h = try self.signingHash();
        const r_value = std.mem.readInt(u256, &self.r, .big);
        const s_value = std.mem.readInt(u256, &self.s, .big);
        const signature = crypto.Signature{
            .v = @intCast(self.v),
            .r = r_value,
            .s = s_value,
        };

        return try crypto.unaudited_recoverAddress(h, signature);
    }

    pub fn signingHash(self: *const Authorization) !Hash {
        // Max RLP([u64 chain_id (<=9B), 20B address (21B), u64 nonce (<=9B)]) is 41 bytes + 1 MAGIC byte.
        // Stack FixedBufferAllocator eliminates page_allocator mmap/munmap syscalls.
        var stack_buf: [512]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&stack_buf);
        const allocator = fba.allocator();

        // RLP encode [chain_id, address, nonce]
        var list = std.array_list.AlignedManaged(u8, null).init(allocator);
        defer list.deinit();

        const chain_id_encoded = try rlp.encode(allocator, self.chain_id);
        defer allocator.free(chain_id_encoded);
        try list.appendSlice(chain_id_encoded);

        const address_encoded = try rlp.encodeBytes(allocator, &self.address.bytes);
        defer allocator.free(address_encoded);
        try list.appendSlice(address_encoded);

        const nonce_encoded = try rlp.encode(allocator, self.nonce);
        defer allocator.free(nonce_encoded);
        try list.appendSlice(nonce_encoded);

        // Stream MAGIC || RLP list header || list body directly into Keccak256
        var hasher = std.crypto.hash.sha3.Keccak256.init(.{});
        hasher.update(&[_]u8{0x05}); // MAGIC byte for EIP-7702
        if (list.items.len <= 55) {
            hasher.update(&[_]u8{@as(u8, @intCast(0xc0 + list.items.len))});
        } else {
            const len_bytes = try rlp.encodeLength(allocator, list.items.len);
            defer allocator.free(len_bytes);
            hasher.update(&[_]u8{@as(u8, @intCast(0xf7 + len_bytes.len))});
            hasher.update(len_bytes);
        }
        hasher.update(list.items);
        var out: Hash = undefined;
        hasher.final(&out);
        return out;
    }

    pub fn validate(self: *const Authorization) !void {
        // EIP-7702: chain_id = 0 is the wildcard (valid on every chain) and a
        // zero delegation address clears the delegation. Both are valid, so
        // only the signature is checked here. Whether chain_id matches the
        // executing chain is the caller's check.

        // y_parity must be 0 or 1 (never 27/28)
        if (self.v > 1) {
            return AuthorizationError.InvalidSignature;
        }
        const r_value = std.mem.readInt(u256, &self.r, .big);
        const s_value = std.mem.readInt(u256, &self.s, .big);
        if (!crypto.isValidSignature(.{ .v = @intCast(self.v), .r = r_value, .s = s_value })) {
            return AuthorizationError.InvalidSignature;
        }
    }
};

// Create a signed authorization
pub fn createAuthorization(
    allocator: Allocator,
    chain_id: u256,
    addr: Address,
    nonce: u64,
    private_key: crypto.PrivateKey,
) !Authorization {
    _ = allocator;
    var auth = Authorization{
        .chain_id = chain_id,
        .address = addr,
        .nonce = nonce,
        .v = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    const h = try auth.signingHash();
    const signature = try crypto.unaudited_signHash(h, private_key);

    // crypto signs with the legacy 27/28 convention; EIP-7702 y_parity is 0/1
    auth.v = if (signature.v >= 27) signature.v - 27 else signature.v;
    if (auth.v > 1) return AuthorizationError.InvalidSignature;
    std.mem.writeInt(u256, &auth.r, signature.r, .big);
    std.mem.writeInt(u256, &auth.s, signature.s, .big);

    return auth;
}

// Authorization list for transaction
pub const AuthorizationList = []const Authorization;

// RLP encode authorization list
pub fn encodeAuthorizationList(allocator: Allocator, auth_list: AuthorizationList) ![]u8 {
    var list = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer list.deinit();

    for (auth_list) |auth| {
        var auth_fields = std.array_list.AlignedManaged(u8, null).init(allocator);
        defer auth_fields.deinit();

        // Encode fields: [chain_id, address, nonce, v, r, s]
        const chain_id_enc = try rlp.encode(allocator, auth.chain_id);
        defer allocator.free(chain_id_enc);
        try auth_fields.appendSlice(chain_id_enc);
        const addr_enc = try rlp.encodeBytes(allocator, &auth.address.bytes);
        defer allocator.free(addr_enc);
        try auth_fields.appendSlice(addr_enc);
        const nonce_enc = try rlp.encode(allocator, auth.nonce);
        defer allocator.free(nonce_enc);
        try auth_fields.appendSlice(nonce_enc);
        // y_parity on the wire is 0 or 1; refuse to emit anything else
        if (auth.v > 1) return AuthorizationError.InvalidSignature;
        const v_enc = try rlp.encode(allocator, auth.v);
        defer allocator.free(v_enc);
        try auth_fields.appendSlice(v_enc);
        const r_enc = try rlp.encodeBytes(allocator, trimLeadingZeros(&auth.r));
        defer allocator.free(r_enc);
        try auth_fields.appendSlice(r_enc);
        const s_enc = try rlp.encodeBytes(allocator, trimLeadingZeros(&auth.s));
        defer allocator.free(s_enc);
        try auth_fields.appendSlice(s_enc);

        // Wrap authorization in RLP list
        if (auth_fields.items.len <= 55) {
            try list.append(@as(u8, @intCast(0xc0 + auth_fields.items.len)));
        } else {
            const len_bytes = try rlp.encodeLength(allocator, auth_fields.items.len);
            defer allocator.free(len_bytes);
            try list.append(@as(u8, @intCast(0xf7 + len_bytes.len)));
            try list.appendSlice(len_bytes);
        }
        try list.appendSlice(auth_fields.items);
    }

    // Wrap entire list
    var result = std.array_list.AlignedManaged(u8, null).init(allocator);
    errdefer result.deinit();
    if (list.items.len <= 55) {
        try result.append(@as(u8, @intCast(0xc0 + list.items.len)));
    } else {
        const len_bytes = try rlp.encodeLength(allocator, list.items.len);
        defer allocator.free(len_bytes);
        try result.append(@as(u8, @intCast(0xf7 + len_bytes.len)));
        try result.appendSlice(len_bytes);
    }
    try result.appendSlice(list.items);

    return result.toOwnedSlice();
}

// Delegation designation
pub const DelegationDesignation = struct {
    authority: Address,
    delegated_address: Address,

    pub fn isActive(self: *const DelegationDesignation) bool {
        // Delegation is active if delegated address is not zero
        // (an authorization for the zero address clears the delegation)
        return !self.delegated_address.isZero();
    }

    pub fn revoke(self: *DelegationDesignation) void {
        self.delegated_address = Address.ZERO;
    }
};

// Batch authorization processing
pub fn processAuthorizations(
    allocator: Allocator,
    auth_list: AuthorizationList,
) ![]DelegationDesignation {
    var delegations = std.array_list.AlignedManaged(DelegationDesignation, null).init(allocator);
    defer delegations.deinit();

    for (auth_list) |auth| {
        // Validate authorization
        try auth.validate();

        // Recover authority
        const auth_addr = try auth.authority();

        // Create delegation
        try delegations.append(.{
            .authority = auth_addr,
            .delegated_address = auth.address,
        });
    }

    return delegations.toOwnedSlice();
}

// Gas costs for EIP-7702
pub const PER_EMPTY_ACCOUNT_COST = 25000;
pub const PER_AUTH_BASE_COST = 12500;

pub fn calculateAuthorizationGasCost(auth_list: AuthorizationList, empty_accounts: usize) u64 {
    const auth_cost = auth_list.len * PER_AUTH_BASE_COST;
    const empty_cost = empty_accounts * PER_EMPTY_ACCOUNT_COST;
    return auth_cost + empty_cost;
}

// Tests

test "authorization creation and recovery" {
    const allocator = testing.allocator;

    const private_key: crypto.PrivateKey = @as([32]u8, @splat(0x42));

    const signer_address = crypto.publicKeyToAddress(try crypto.unaudited_getPublicKey(private_key));
    const target_address = try Address.fromHex("0x1111111111111111111111111111111111111111");

    const auth = try createAuthorization(
        allocator,
        1, // chain_id
        target_address,
        0, // nonce
        private_key,
    );

    // Validate
    try auth.validate();

    // Recover authority
    const auth_addr = try auth.authority();
    try testing.expectEqual(signer_address, auth_addr);
}

test "authorization validation" {
    var auth = Authorization{
        .chain_id = 1,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    // Valid
    try auth.validate();

    // Wildcard chain ID is valid (EIP-7702)
    auth.chain_id = 0;
    try auth.validate();
    auth.chain_id = 1;

    // Zero address clears delegation and is valid (EIP-7702)
    auth.address = Address.ZERO;
    try auth.validate();

    // y_parity must be 0 or 1
    auth.v = 1;
    try auth.validate();
    auth.v = 27;
    try testing.expectError(AuthorizationError.InvalidSignature, auth.validate());
    auth.v = 28;
    try testing.expectError(AuthorizationError.InvalidSignature, auth.validate());
    auth.v = 2;
    try testing.expectError(AuthorizationError.InvalidSignature, auth.validate());
}

test "createAuthorization yields y_parity 0 or 1 and round-trips wildcard chain and zero address" {
    const allocator = testing.allocator;

    const keys = [_]crypto.PrivateKey{ @as([32]u8, @splat(0x01)), @as([32]u8, @splat(0x02)), @as([32]u8, @splat(0x42)), @as([32]u8, @splat(0x99)) };
    var seen = [_]bool{ false, false };
    for (keys) |key| {
        const signer = crypto.publicKeyToAddress(try crypto.unaudited_getPublicKey(key));
        var nonce: u64 = 0;
        while (nonce < 8) : (nonce += 1) {
            // chain_id 0 (wildcard) + zero address (clear delegation)
            const auth = try createAuthorization(allocator, 0, Address.ZERO, nonce, key);
            try testing.expect(auth.v == 0 or auth.v == 1);
            seen[@intCast(auth.v)] = true;
            try auth.validate();
            try testing.expectEqual(signer, try auth.authority());
        }
    }
    // Both parities occur across 32 signatures
    try testing.expect(seen[0] and seen[1]);
}

test "processAuthorizations accepts wildcard chain and clears delegation for zero address" {
    const allocator = testing.allocator;
    const key: crypto.PrivateKey = @as([32]u8, @splat(0x42));
    const signer = crypto.publicKeyToAddress(try crypto.unaudited_getPublicKey(key));

    const auth_list = [_]Authorization{try createAuthorization(allocator, 0, Address.ZERO, 0, key)};
    const delegations = try processAuthorizations(allocator, &auth_list);
    defer allocator.free(delegations);

    try testing.expectEqual(@as(usize, 1), delegations.len);
    try testing.expectEqual(signer, delegations[0].authority);
    try testing.expect(!delegations[0].isActive());
}

test "encodeAuthorizationList encodes y_parity as 0/1 and rejects 27/28" {
    const allocator = testing.allocator;

    var auth = Authorization{
        .chain_id = 1,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 1,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const encoded = try encodeAuthorizationList(allocator, &[_]Authorization{auth});
    defer allocator.free(encoded);
    // outer list (0xf8 len), inner list (0xf8 len), chain_id, 0x94 + 20 addr bytes, nonce, y_parity
    try testing.expectEqual(@as(u8, 0xf8), encoded[0]);
    try testing.expectEqual(@as(u8, 0xf8), encoded[2]);
    try testing.expectEqual(@as(u8, 0x01), encoded[4]); // chain_id
    try testing.expectEqual(@as(u8, 0x94), encoded[5]);
    try testing.expectEqual(@as(u8, 0x80), encoded[26]); // nonce 0
    try testing.expectEqual(@as(u8, 0x01), encoded[27]); // y_parity 1
    try testing.expectEqual(@as(u8, 0xa0), encoded[28]); // r

    auth.v = 0;
    const encoded0 = try encodeAuthorizationList(allocator, &[_]Authorization{auth});
    defer allocator.free(encoded0);
    try testing.expectEqual(@as(u8, 0x80), encoded0[27]); // y_parity 0

    for ([_]u64{ 2, 27, 28, 256 }) |bad| {
        auth.v = bad;
        try testing.expectError(AuthorizationError.InvalidSignature, encodeAuthorizationList(allocator, &[_]Authorization{auth}));
    }
}

test "authorization list encoding" {
    const allocator = testing.allocator;

    const private_key: crypto.PrivateKey = @as([32]u8, @splat(0x42));

    const auth1 = try createAuthorization(
        allocator,
        1,
        try Address.fromHex("0x1111111111111111111111111111111111111111"),
        0,
        private_key,
    );

    const auth2 = try createAuthorization(
        allocator,
        1,
        try Address.fromHex("0x2222222222222222222222222222222222222222"),
        1,
        private_key,
    );

    const auth_list = [_]Authorization{ auth1, auth2 };

    const encoded = try encodeAuthorizationList(allocator, &auth_list);
    defer allocator.free(encoded);

    // Should produce valid RLP
    try testing.expect(encoded.len > 0);
    try testing.expect(encoded[0] >= 0xc0); // RLP list prefix
}

test "delegation designation" {
    var delegation = DelegationDesignation{
        .authority = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .delegated_address = try Address.fromHex("0x2222222222222222222222222222222222222222"),
    };

    // Should be active
    try testing.expect(delegation.isActive());

    // Revoke delegation
    delegation.revoke();
    try testing.expect(!delegation.isActive());
    try testing.expectEqual(Address.ZERO, delegation.delegated_address);
}

test "batch authorization processing" {
    const allocator = testing.allocator;

    const private_key1: crypto.PrivateKey = @as([32]u8, @splat(0x01));
    const private_key2: crypto.PrivateKey = @as([32]u8, @splat(0x02));

    const auth1 = try createAuthorization(
        allocator,
        1,
        try Address.fromHex("0x1111111111111111111111111111111111111111"),
        0,
        private_key1,
    );

    const auth2 = try createAuthorization(
        allocator,
        1,
        try Address.fromHex("0x2222222222222222222222222222222222222222"),
        0,
        private_key2,
    );

    const auth_list = [_]Authorization{ auth1, auth2 };

    const delegations = try processAuthorizations(allocator, &auth_list);
    defer allocator.free(delegations);

    try testing.expectEqual(@as(usize, 2), delegations.len);
    try testing.expect(delegations[0].isActive());
    try testing.expect(delegations[1].isActive());
}

test "authorization gas cost calculation" {
    const auth_list = [_]Authorization{
        .{
            .chain_id = 1,
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .nonce = 0,
            .v = 0,
            .r = @as([32]u8, @splat(0x12)),
            .s = @as([32]u8, @splat(0x34)),
        },
        .{
            .chain_id = 1,
            .address = try Address.fromHex("0x2222222222222222222222222222222222222222"),
            .nonce = 0,
            .v = 0,
            .r = @as([32]u8, @splat(0x56)),
            .s = @as([32]u8, @splat(0x78)),
        },
    };

    // 2 authorizations, 1 empty account
    const gas_cost = calculateAuthorizationGasCost(&auth_list, 1);

    // Expected: 2 * 12500 + 1 * 25000 = 50000
    try testing.expectEqual(@as(u64, 50000), gas_cost);
}

test "authority() recovers correct signer address" {
    const allocator = testing.allocator;

    const private_key: crypto.PrivateKey = @as([32]u8, @splat(0x42));
    const expected_signer = crypto.publicKeyToAddress(try crypto.unaudited_getPublicKey(private_key));
    const target = try Address.fromHex("0x1111111111111111111111111111111111111111");

    const auth = try createAuthorization(
        allocator,
        1,
        target,
        0,
        private_key,
    );

    const recovered = try auth.authority();
    try testing.expectEqual(expected_signer, recovered);
}

test "authority() recovers correct signer with different nonces" {
    const allocator = testing.allocator;

    const private_key: crypto.PrivateKey = @as([32]u8, @splat(0x99));
    const expected_signer = crypto.publicKeyToAddress(try crypto.unaudited_getPublicKey(private_key));
    const target = try Address.fromHex("0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");

    const nonces = [_]u64{ 0, 1, 100, 999999, std.math.maxInt(u64) };

    for (nonces) |nonce| {
        const auth = try createAuthorization(
            allocator,
            1,
            target,
            nonce,
            private_key,
        );

        const recovered = try auth.authority();
        try testing.expectEqual(expected_signer, recovered);
    }
}

test "signingHash() produces consistent hashes" {
    const allocator = testing.allocator;
    _ = allocator;

    const addr = try Address.fromHex("0x1111111111111111111111111111111111111111");
    const auth1 = Authorization{
        .chain_id = 1,
        .address = addr,
        .nonce = 42,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const auth2 = Authorization{
        .chain_id = 1,
        .address = addr,
        .nonce = 42,
        .v = 1,
        .r = @as([32]u8, @splat(0xff)),
        .s = @as([32]u8, @splat(0xaa)),
    };

    const hash1 = try auth1.signingHash();
    const hash2 = try auth2.signingHash();

    try testing.expectEqual(hash1, hash2);
}

test "signingHash() produces different hashes for different inputs" {
    const allocator = testing.allocator;
    _ = allocator;

    const addr = try Address.fromHex("0x1111111111111111111111111111111111111111");
    const auth1 = Authorization{
        .chain_id = 1,
        .address = addr,
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const auth2 = Authorization{
        .chain_id = 1,
        .address = addr,
        .nonce = 1,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const auth3 = Authorization{
        .chain_id = 2,
        .address = addr,
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const hash1 = try auth1.signingHash();
    const hash2 = try auth2.signingHash();
    const hash3 = try auth3.signingHash();

    try testing.expect(!std.mem.eql(u8, &hash1, &hash2));
    try testing.expect(!std.mem.eql(u8, &hash1, &hash3));
    try testing.expect(!std.mem.eql(u8, &hash2, &hash3));
}

test "signingHash() handles edge case nonce values" {
    const allocator = testing.allocator;
    _ = allocator;

    const addr = try Address.fromHex("0x1111111111111111111111111111111111111111");

    const auth_zero = Authorization{
        .chain_id = 1,
        .address = addr,
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const auth_max = Authorization{
        .chain_id = 1,
        .address = addr,
        .nonce = std.math.maxInt(u64),
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    const hash_zero = try auth_zero.signingHash();
    const hash_max = try auth_max.signingHash();

    try testing.expect(hash_zero.len == 32);
    try testing.expect(hash_max.len == 32);
    try testing.expect(!std.mem.eql(u8, &hash_zero, &hash_max));
}

test "validate() accepts wildcard chain ID 0" {
    const allocator = testing.allocator;
    _ = allocator;

    var auth = Authorization{
        .chain_id = 0,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    try auth.validate();
}

test "validate() accepts zero delegation address" {
    const allocator = testing.allocator;
    _ = allocator;

    var auth = Authorization{
        .chain_id = 1,
        .address = Address.ZERO,
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    try auth.validate();
}

test "validate() rejects signature with r=0" {
    const allocator = testing.allocator;
    _ = allocator;

    var auth = Authorization{
        .chain_id = 1,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0x34)),
    };

    try testing.expectError(AuthorizationError.InvalidSignature, auth.validate());
}

test "validate() rejects signature with s=0" {
    const allocator = testing.allocator;
    _ = allocator;

    var auth = Authorization{
        .chain_id = 1,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0)),
    };

    try testing.expectError(AuthorizationError.InvalidSignature, auth.validate());
}

test "validate() rejects signature with r >= N" {
    const allocator = testing.allocator;
    _ = allocator;

    const secp256k1_n: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;
    var r_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &r_bytes, secp256k1_n, .big);

    var auth = Authorization{
        .chain_id = 1,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 0,
        .r = r_bytes,
        .s = @as([32]u8, @splat(0x34)),
    };

    try testing.expectError(AuthorizationError.InvalidSignature, auth.validate());
}

test "validate() rejects signature with s >= N" {
    const allocator = testing.allocator;
    _ = allocator;

    const secp256k1_n: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;
    var s_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &s_bytes, secp256k1_n, .big);

    var auth = Authorization{
        .chain_id = 1,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = s_bytes,
    };

    try testing.expectError(AuthorizationError.InvalidSignature, auth.validate());
}

test "validate() rejects malleable signature (high S-value)" {
    const allocator = testing.allocator;
    _ = allocator;

    const secp256k1_n: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;
    const half_n = secp256k1_n >> 1;
    const high_s = half_n + 1;

    var s_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &s_bytes, high_s, .big);

    var auth = Authorization{
        .chain_id = 1,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = s_bytes,
    };

    try testing.expectError(AuthorizationError.InvalidSignature, auth.validate());
}

test "validate() accepts signature with s = N/2 (boundary)" {
    const allocator = testing.allocator;
    _ = allocator;

    const secp256k1_n: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;
    const half_n = secp256k1_n >> 1;

    var r_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &r_bytes, 0x12345678, .big);

    var s_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &s_bytes, half_n, .big);

    var auth = Authorization{
        .chain_id = 1,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 0,
        .r = r_bytes,
        .s = s_bytes,
    };

    try auth.validate();
}

test "validate() accepts signature with s = 1 (minimum)" {
    const allocator = testing.allocator;
    _ = allocator;

    var r_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &r_bytes, 0x12345678, .big);

    var s_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &s_bytes, 1, .big);

    var auth = Authorization{
        .chain_id = 1,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 0,
        .r = r_bytes,
        .s = s_bytes,
    };

    try auth.validate();
}

test "validate() accepts signature with r = N-1 (maximum valid)" {
    const allocator = testing.allocator;
    _ = allocator;

    const secp256k1_n: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;
    const max_r = secp256k1_n - 1;

    var r_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &r_bytes, max_r, .big);

    var s_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &s_bytes, 0x12345678, .big);

    var auth = Authorization{
        .chain_id = 1,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 0,
        .r = r_bytes,
        .s = s_bytes,
    };

    try auth.validate();
}

// Type checking functions

/// Check if authorization is fully signed (has signature fields)
pub fn isItem(auth: *const Authorization) bool {
    // Check if signature fields are non-zero
    const r_zero = std.mem.allEqual(u8, &auth.r, 0);
    const s_zero = std.mem.allEqual(u8, &auth.s, 0);
    return !r_zero and !s_zero;
}

/// Check if authorization is unsigned (missing signature)
pub fn isUnsigned(chain_id: u256, addr: Address, nonce: u64) bool {
    // Every (chain_id, address, nonce) triple is a valid unsigned authorization:
    // chain_id = 0 is the EIP-7702 wildcard and the zero address clears delegation.
    _ = chain_id;
    _ = addr;
    _ = nonce;
    return true;
}

/// Compare two authorizations for equality
pub fn equalsAuth(a: *const Authorization, b: *const Authorization) bool {
    if (a.chain_id != b.chain_id) return false;
    if (!a.address.equals(b.address)) return false;
    if (a.nonce != b.nonce) return false;
    if (a.v != b.v) return false;
    if (!std.mem.eql(u8, &a.r, &b.r)) return false;
    if (!std.mem.eql(u8, &a.s, &b.s)) return false;
    return true;
}

/// Format authorization to human-readable string
/// Caller owns returned memory and must free it
pub fn format(allocator: Allocator, auth: *const Authorization) ![]u8 {
    // Format: "Authorization(chain=1, to=0x1111...1111, nonce=0, r=0x12..., s=0x34..., v=0)"
    var list = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer list.deinit();

    // Build format string
    try list.appendSlice("Authorization(chain=");
    const chain_str = try std.fmt.allocPrint(allocator, "{d}", .{auth.chain_id});
    defer allocator.free(chain_str);
    try list.appendSlice(chain_str);

    try list.appendSlice(", to=");
    const addr_hex = auth.address.toHex();
    const addr_short = try std.fmt.allocPrint(allocator, "0x{s}...{s}", .{ addr_hex[2..6], addr_hex[38..42] });
    defer allocator.free(addr_short);
    try list.appendSlice(addr_short);

    try list.appendSlice(", nonce=");
    const nonce_str = try std.fmt.allocPrint(allocator, "{d}", .{auth.nonce});
    defer allocator.free(nonce_str);
    try list.appendSlice(nonce_str);

    // Format r
    try list.appendSlice(", r=0x");
    const r_value = std.mem.readInt(u256, &auth.r, .big);
    const r_str = try std.fmt.allocPrint(allocator, "{x}", .{r_value});
    defer allocator.free(r_str);
    try list.appendSlice(r_str);

    // Format s
    try list.appendSlice(", s=0x");
    const s_value = std.mem.readInt(u256, &auth.s, .big);
    const s_str = try std.fmt.allocPrint(allocator, "{x}", .{s_value});
    defer allocator.free(s_str);
    try list.appendSlice(s_str);

    // Format v
    try list.appendSlice(", v=");
    const v_str = try std.fmt.allocPrint(allocator, "{d}", .{auth.v});
    defer allocator.free(v_str);
    try list.appendSlice(v_str);

    try list.append(')');

    return list.toOwnedSlice();
}

test "isItem() detects signed authorization" {
    const allocator = testing.allocator;
    _ = allocator;

    var signed_auth = Authorization{
        .chain_id = 1,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    try testing.expect(isItem(&signed_auth));

    // Unsigned (zero signature)
    var unsigned_auth = Authorization{
        .chain_id = 1,
        .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0)),
        .s = @as([32]u8, @splat(0)),
    };

    try testing.expect(!isItem(&unsigned_auth));
}

test "isUnsigned() validates unsigned authorization fields" {
    const allocator = testing.allocator;
    _ = allocator;

    const addr = try Address.fromHex("0x1111111111111111111111111111111111111111");

    // Valid unsigned
    try testing.expect(isUnsigned(1, addr, 0));
    try testing.expect(isUnsigned(1, addr, 42));

    // Valid: wildcard chain_id
    try testing.expect(isUnsigned(0, addr, 0));

    // Valid: zero address clears delegation
    try testing.expect(isUnsigned(1, Address.ZERO, 0));
}

test "equalsAuth() compares authorizations" {
    const allocator = testing.allocator;
    _ = allocator;

    const addr1 = try Address.fromHex("0x1111111111111111111111111111111111111111");
    const addr2 = try Address.fromHex("0x2222222222222222222222222222222222222222");

    var auth1 = Authorization{
        .chain_id = 1,
        .address = addr1,
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    var auth2 = Authorization{
        .chain_id = 1,
        .address = addr1,
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    var auth3 = Authorization{
        .chain_id = 1,
        .address = addr2,
        .nonce = 0,
        .v = 0,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };

    // Same authorizations
    try testing.expect(equalsAuth(&auth1, &auth2));

    // Different address
    try testing.expect(!equalsAuth(&auth1, &auth3));

    // Different nonce
    auth2.nonce = 1;
    try testing.expect(!equalsAuth(&auth1, &auth2));
}

test "format() produces human-readable string" {
    const allocator = testing.allocator;

    const addr = try Address.fromHex("0x1111111111111111111111111111111111111111");
    var r_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &r_bytes, 0x123456, .big);
    var s_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &s_bytes, 0x789abc, .big);

    var auth = Authorization{
        .chain_id = 1,
        .address = addr,
        .nonce = 42,
        .v = 0,
        .r = r_bytes,
        .s = s_bytes,
    };

    const formatted = try format(allocator, &auth);
    defer allocator.free(formatted);

    // Should contain key components
    try testing.expect(std.mem.indexOf(u8, formatted, "Authorization") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "chain=1") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "nonce=42") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "v=0") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "0x1111...1111") != null);
}

// Expected canonical RLP of a u256 chain_id, built independently of rlp.encode.
fn expectedChainIdRlp(buf: *[33]u8, chain_id: u256) []const u8 {
    var be: [32]u8 = undefined;
    std.mem.writeInt(u256, &be, chain_id, .big);
    const minimal = trimLeadingZeros(&be);
    if (minimal.len == 0) {
        buf[0] = 0x80;
        return buf[0..1];
    }
    if (minimal.len == 1 and minimal[0] < 0x80) {
        buf[0] = minimal[0];
        return buf[0..1];
    }
    buf[0] = 0x80 + @as(u8, @intCast(minimal.len));
    @memcpy(buf[1 .. 1 + minimal.len], minimal);
    return buf[0 .. 1 + minimal.len];
}

const u256_chain_ids = [_]u256{ 0, 1, @as(u256, 1) << 64, std.math.maxInt(u256) };

test "signingHash() encodes u256 chain_id canonically (0, 1, 2^64, max)" {
    const addr = try Address.fromHex("0x1111111111111111111111111111111111111111");

    var hashes: [u256_chain_ids.len]Hash = undefined;
    for (u256_chain_ids, 0..) |chain_id, i| {
        const auth = Authorization{
            .chain_id = chain_id,
            .address = addr,
            .nonce = 7,
            .v = 0,
            .r = @as([32]u8, @splat(0)),
            .s = @as([32]u8, @splat(0)),
        };

        // keccak256(0x05 || rlp([chain_id, address, nonce]))
        var chain_buf: [33]u8 = undefined;
        const chain_rlp = expectedChainIdRlp(&chain_buf, chain_id);
        var preimage: [2 + 33 + 21 + 1]u8 = undefined;
        const payload_len = chain_rlp.len + 21 + 1;
        preimage[0] = 0x05;
        preimage[1] = 0xc0 + @as(u8, @intCast(payload_len));
        @memcpy(preimage[2 .. 2 + chain_rlp.len], chain_rlp);
        preimage[2 + chain_rlp.len] = 0x94;
        @memcpy(preimage[3 + chain_rlp.len .. 23 + chain_rlp.len], &addr.bytes);
        preimage[23 + chain_rlp.len] = 0x07;

        hashes[i] = try auth.signingHash();
        try testing.expectEqual(hash.keccak256(preimage[0 .. 2 + payload_len]), hashes[i]);
    }

    // All four chain ids sign distinct hashes; 2^64 must not truncate to 0
    for (hashes, 0..) |a, i| {
        for (hashes[i + 1 ..]) |b| {
            try testing.expect(!std.mem.eql(u8, &a, &b));
        }
    }
}

test "encodeAuthorizationList encodes u256 chain_id canonically (0, 1, 2^64, max)" {
    const allocator = testing.allocator;
    const addr = try Address.fromHex("0x1111111111111111111111111111111111111111");

    for (u256_chain_ids) |chain_id| {
        const auth = Authorization{
            .chain_id = chain_id,
            .address = addr,
            .nonce = 0,
            .v = 1,
            .r = @as([32]u8, @splat(0x12)),
            .s = @as([32]u8, @splat(0x34)),
        };

        const encoded = try encodeAuthorizationList(allocator, &[_]Authorization{auth});
        defer allocator.free(encoded);

        var chain_buf: [33]u8 = undefined;
        const chain_rlp = expectedChainIdRlp(&chain_buf, chain_id);

        // inner payload: chain_id + address(21) + nonce(1) + y_parity(1) + r(33) + s(33)
        const inner_len = chain_rlp.len + 21 + 1 + 1 + 33 + 33;
        try testing.expectEqual(inner_len + 4, encoded.len);
        try testing.expectEqual(@as(u8, 0xf8), encoded[0]);
        try testing.expectEqual(@as(u8, @intCast(inner_len + 2)), encoded[1]);
        try testing.expectEqual(@as(u8, 0xf8), encoded[2]);
        try testing.expectEqual(@as(u8, @intCast(inner_len)), encoded[3]);
        try testing.expectEqualSlices(u8, chain_rlp, encoded[4 .. 4 + chain_rlp.len]);
        try testing.expectEqual(@as(u8, 0x94), encoded[4 + chain_rlp.len]);
    }
}

test "u256 chain_id signs, validates, recovers, compares and formats (0, 1, 2^64, max)" {
    const allocator = testing.allocator;
    const key: crypto.PrivateKey = @as([32]u8, @splat(0x42));
    const signer = crypto.publicKeyToAddress(try crypto.unaudited_getPublicKey(key));
    const addr = try Address.fromHex("0x1111111111111111111111111111111111111111");

    const decimals = [_][]const u8{
        "chain=0,",
        "chain=1,",
        "chain=18446744073709551616,",
        "chain=115792089237316195423570985008687907853269984665640564039457584007913129639935,",
    };

    var prev: ?Authorization = null;
    for (u256_chain_ids, decimals) |chain_id, decimal| {
        const auth = try createAuthorization(allocator, chain_id, addr, 3, key);
        try testing.expectEqual(chain_id, auth.chain_id);
        try auth.validate();
        try testing.expectEqual(signer, try auth.authority());
        try testing.expect(isUnsigned(chain_id, addr, 3));

        // Signature is bound to the full 256-bit chain_id
        var other = auth;
        other.chain_id = chain_id ^ (@as(u256, 1) << 200);
        try testing.expect(!equalsAuth(&auth, &other));
        const recovered = other.authority() catch Address.ZERO;
        try testing.expect(!recovered.equals(signer));

        if (prev) |p| try testing.expect(!equalsAuth(&auth, &p));
        prev = auth;

        const formatted = try format(allocator, &auth);
        defer allocator.free(formatted);
        try testing.expect(std.mem.indexOf(u8, formatted, decimal) != null);
    }
}

test "encodeAuthorizationList leaks nothing under allocation failure" {
    const auth = Authorization{
        .chain_id = 1,
        .address = Address{ .bytes = @splat(0x11) },
        .nonce = 7,
        .v = 1,
        .r = @as([32]u8, @splat(0x12)),
        .s = @as([32]u8, @splat(0x34)),
    };
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(allocator: Allocator, list: []const Authorization) !void {
            const encoded = try encodeAuthorizationList(allocator, list);
            defer allocator.free(encoded);
            try testing.expectEqual(@as(u8, 0xf8), encoded[0]);
        }
    }.run, .{@as([]const Authorization, &[_]Authorization{ auth, auth })});
}
