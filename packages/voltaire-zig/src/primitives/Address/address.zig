const std = @import("std");
const crypto = std.crypto;
const rlp = @import("../Rlp/Rlp.zig");

const starts_with = std.mem.startsWith;
const hex_to_bytes = std.fmt.hexToBytes;
const bytes_to_hex = std.fmt.bytesToHex;
const Case = std.fmt.Case;
const Keccak256 = crypto.hash.sha3.Keccak256;

pub const Address = @This();

bytes: [20]u8,

/// Format address for std.fmt output
pub fn format(
    self: Address,
    writer: *std.Io.Writer,
) std.Io.Writer.Error!void {
    const hex = addressToHex(self);
    try writer.writeAll(&hex);
}

/// Format address as number for std.fmt hex output
pub fn formatNumber(
    self: Address,
    writer: *std.Io.Writer,
    options: std.fmt.Number,
) std.Io.Writer.Error!void {
    _ = options;
    const hex = addressToHex(self);
    try writer.writeAll(&hex);
}

pub const ZERO_ADDRESS: Address = .{ .bytes = [20]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 } };

// Error types for Address operations
pub const CalculateAddressError = std.mem.Allocator.Error || rlp.EncodeError;
pub const CalculateCreate2AddressError = std.mem.Allocator.Error;

pub fn zero() Address {
    return ZERO_ADDRESS;
}

pub const ZERO = ZERO_ADDRESS;

pub fn toU256(addr: Address) u256 {
    var result: u256 = 0;
    for (addr.bytes) |byte| {
        result = (result << 8) | byte;
    }
    return result;
}

pub fn fromU256(value: u256) Address {
    var addr: Address = undefined;
    var v = value;
    for (0..20) |i| {
        addr.bytes[19 - i] = @truncate(v & 0xFF);
        v >>= 8;
    }
    return addr;
}

pub fn fromNumber(value: anytype) Address {
    const T = @TypeOf(value);
    if (T == u256 or T == comptime_int) {
        return fromU256(@intCast(value));
    }
    const int_val: u256 = @intCast(value);
    return fromU256(int_val);
}

pub fn fromHex(hex_str: []const u8) !Address {
    // Accept with or without 0x prefix
    var slice = hex_str;
    if (slice.len >= 2 and (slice[0] == '0' and (slice[1] == 'x' or slice[1] == 'X'))) {
        if (slice.len != 42) return error.InvalidHexFormat;
        slice = slice[2..];
    } else {
        if (slice.len != 40) return error.InvalidHexFormat;
    }

    var addr: Address = undefined;
    _ = hex_to_bytes(&addr.bytes, slice) catch return error.InvalidHexString;
    return addr;
}

pub fn fromPublicKey(public_key_x: u256, public_key_y: u256) Address {
    var pub_key_bytes: [64]u8 = undefined;
    std.mem.writeInt(u256, pub_key_bytes[0..32], public_key_x, .big);
    std.mem.writeInt(u256, pub_key_bytes[32..64], public_key_y, .big);

    var hash: [32]u8 = undefined;
    Keccak256.hash(&pub_key_bytes, &hash, .{});

    var address: Address = undefined;
    @memcpy(&address.bytes, hash[12..32]);
    return address;
}

pub fn toHex(address: Address) [42]u8 {
    return addressToHex(address);
}

pub fn toChecksummed(address: Address) [42]u8 {
    return addressToChecksumHex(address);
}

/// Use EIP-1191 for RSK Mainnet (30) and Testnet (31), and EIP-55 for other chains.
pub fn toChecksummedWithChainId(address: Address, chain_id: u64) [42]u8 {
    const prefix: []const u8 = switch (chain_id) {
        30 => "30" ++ "0x",
        31 => "31" ++ "0x",
        else => "",
    };
    return checksumHex(address, prefix);
}

pub fn toLowercase(address: Address) [42]u8 {
    return addressToHex(address);
}

pub fn toUppercase(address: Address) [42]u8 {
    return formatWithCase(address, true);
}

pub fn toAbiEncoded(address: Address) [32]u8 {
    var result: [32]u8 = @as([32]u8, @splat(0));
    @memcpy(result[12..32], &address.bytes);
    return result;
}

/// Decode an ABI-encoded address word. Strict per the Solidity ABI: the
/// 12 leading padding bytes must be zero (matches TS `fromAbiEncoded`).
pub fn fromAbiEncoded(bytes: []const u8) !Address {
    if (bytes.len != 32) return error.InvalidAbiEncodedLength;
    for (bytes[0..12]) |b| {
        if (b != 0) return error.InvalidAbiEncodedPadding;
    }
    return fromBytes(bytes[12..32]);
}

pub fn toShortHex(address: Address) [14]u8 {
    const hex = addressToHex(address);
    var result: [14]u8 = undefined;
    @memcpy(result[0..8], hex[0..8]); // "0x" + first 6 chars
    result[8] = '.';
    result[9] = '.';
    result[10] = '.';
    @memcpy(result[11..14], hex[39..42]); // last 3 chars
    return result;
}

pub fn compare(a: Address, b: Address) i8 {
    for (a.bytes, b.bytes) |a_byte, b_byte| {
        if (a_byte < b_byte) return -1;
        if (a_byte > b_byte) return 1;
    }
    return 0;
}

pub fn lessThan(a: Address, b: Address) bool {
    return compare(a, b) < 0;
}

pub fn greaterThan(a: Address, b: Address) bool {
    return compare(a, b) > 0;
}

pub fn isZero(address: Address) bool {
    return std.mem.eql(u8, &address.bytes, &ZERO_ADDRESS.bytes);
}

pub fn equals(a: Address, b: Address) bool {
    return std.mem.eql(u8, &a.bytes, &b.bytes);
}

pub fn eql(self: Address, other: Address) bool {
    return equals(self, other);
}

pub const FromBytesError = error{InvalidAddressLength};

pub fn fromBytes(bytes: []const u8) FromBytesError!Address {
    if (bytes.len != 20) return error.InvalidAddressLength;
    var addr: Address = undefined;
    @memcpy(&addr.bytes, bytes[0..20]);
    return addr;
}

pub fn fromBase64(allocator: std.mem.Allocator, b64_str: []const u8) !Address {
    const base64 = std.base64.standard.Decoder;
    const decoded_size = try base64.calcSizeForSlice(b64_str);

    if (decoded_size != 20) return error.InvalidAddressLength;

    var buffer: [20]u8 = undefined;
    try base64.decode(&buffer, b64_str);

    _ = allocator; // unused but kept for consistency with potential future needs
    return fromBytes(&buffer);
}

pub fn clone(address: Address) Address {
    var result: Address = undefined;
    @memcpy(&result.bytes, &address.bytes);
    return result;
}

pub fn toBytes(address: Address) [20]u8 {
    return address.bytes;
}

pub fn is(value: anytype) bool {
    const T = @TypeOf(value);
    if (T != Address) return false;
    return true;
}

pub fn sortAddresses(allocator: std.mem.Allocator, addresses: []const Address) ![]Address {
    if (addresses.len == 0) {
        return &[_]Address{};
    }

    const result = try allocator.alloc(Address, addresses.len);
    @memcpy(result, addresses);

    std.mem.sort(Address, result, {}, struct {
        fn lessThan(_: void, a: Address, b: Address) bool {
            return compare(a, b) < 0;
        }
    }.lessThan);

    return result;
}

pub fn deduplicateAddresses(allocator: std.mem.Allocator, addresses: []const Address) ![]Address {
    if (addresses.len == 0) {
        return &[_]Address{};
    }

    var result = std.ArrayList(Address).empty;
    defer result.deinit(allocator);

    var seen = std.AutoHashMap([20]u8, void).init(allocator);
    defer seen.deinit();

    for (addresses) |addr| {
        const entry = try seen.getOrPut(addr.bytes);
        if (!entry.found_existing) {
            try result.append(allocator, addr);
        }
    }

    return result.toOwnedSlice(allocator);
}

pub fn isValid(addr_str: []const u8) bool {
    return isValidAddress(addr_str);
}

pub fn isValidChecksum(addr_str: []const u8) bool {
    return isValidChecksumAddress(addr_str);
}

pub fn formatWithCase(address: Address, uppercase: bool) [42]u8 {
    if (uppercase) {
        var result: [42]u8 = undefined;
        result[0] = '0';
        result[1] = 'x';
        const hex = bytes_to_hex(&address.bytes, .upper);
        @memcpy(result[2..], &hex);
        return result;
    } else {
        return addressToHex(address);
    }
}

pub fn addressFromHex(comptime hex: [42]u8) Address {
    if (!starts_with(u8, &hex, "0x"))
        @compileError("hex must start with '0x'");

    var out: Address = undefined;
    _ = hex_to_bytes(&out.bytes, hex[2..]) catch {
        @compileError("invalid hex string in addressFromHex");
    };
    return out;
}

pub fn addressFromPublicKey(public_key: PublicKey) Address {
    return public_key.toAddress();
}

pub fn addressToHex(address: Address) [42]u8 {
    var result: [42]u8 = undefined;
    result[0] = '0';
    result[1] = 'x';
    const hex = bytes_to_hex(&address.bytes, .lower);
    @memcpy(result[2..], &hex);
    return result;
}

pub fn addressToChecksumHex(address: Address) [42]u8 {
    return checksumHex(address, "");
}

fn checksumHex(address: Address, prefix: []const u8) [42]u8 {
    var result = addressToHex(address);
    var keccak = Keccak256.init(.{});
    keccak.update(prefix);
    keccak.update(result[2..]);
    var hash: [32]u8 = undefined;
    keccak.final(&hash);

    for (result[2..], 0..) |*digit, i| {
        const byte = hash[i / 2];
        const nibble = if (i % 2 == 0) byte >> 4 else byte & 0x0f;
        if (nibble >= 8) digit.* = std.ascii.toUpper(digit.*);
    }
    return result;
}

pub const CompressedPublicKey = struct {
    prefix: u8,
    x: [32]u8,
};

pub const PublicKey = struct {
    prefix: u8,
    x: [32]u8,
    y: [32]u8,

    pub fn fromHex(hex: []const u8) !PublicKey {
        if (hex.len < 2 or !std.mem.eql(u8, hex[0..2], "0x"))
            return error.InvalidPublicKeyFormat;

        if (hex.len == 2 + 130) {
            if (hex[2] != '0' or hex[3] != '4')
                return error.InvalidPublicKeyPrefix;

            var key = PublicKey{
                .prefix = 0x04,
                .x = undefined,
                .y = undefined,
            };

            _ = hex_to_bytes(&key.x, hex[4..68]) catch return error.InvalidHexString;
            _ = hex_to_bytes(&key.y, hex[68..132]) catch return error.InvalidHexString;

            return key;
        } else if (hex.len == 2 + 128) {
            var key = PublicKey{
                .prefix = 0x04,
                .x = undefined,
                .y = undefined,
            };

            _ = hex_to_bytes(&key.x, hex[2..66]) catch return error.InvalidHexString;
            _ = hex_to_bytes(&key.y, hex[66..130]) catch return error.InvalidHexString;

            return key;
        }

        return error.InvalidPublicKeyLength;
    }

    fn toAddress(self: PublicKey) Address {
        var hash: [32]u8 = undefined;
        var pubkey_bytes: [64]u8 = undefined;

        @memcpy(pubkey_bytes[0..32], &self.x);

        if (self.prefix == 0x04) {
            @memcpy(pubkey_bytes[32..64], &self.y);
        }

        Keccak256.hash(&pubkey_bytes, &hash, .{});

        var address: Address = undefined;
        @memcpy(&address.bytes, hash[12..32]);

        return address;
    }
};

pub fn isValidAddress(addr_str: []const u8) bool {
    // Support with or without 0x prefix
    var slice = addr_str;
    if (slice.len >= 2 and (slice[0] == '0' and (slice[1] == 'x' or slice[1] == 'X'))) {
        if (slice.len != 42) return false;
        slice = slice[2..];
    } else {
        if (slice.len != 40) return false;
    }

    for (slice) |c| {
        const valid = switch (c) {
            '0'...'9', 'a'...'f', 'A'...'F' => true,
            else => false,
        };
        if (!valid) return false;
    }

    return true;
}

pub fn isValidChecksumAddress(addr_str: []const u8) bool {
    if (!isValidAddress(addr_str))
        return false;

    // Normalize to ensure we compare like-for-like
    if (starts_with(u8, addr_str, "0x") or starts_with(u8, addr_str, "0X")) {
        var addr: Address = undefined;
        _ = hex_to_bytes(&addr.bytes, addr_str[2..]) catch return false;
        const checksummed = addressToChecksumHex(addr);
        return std.mem.eql(u8, &checksummed, addr_str);
    } else {
        var addr: Address = undefined;
        _ = hex_to_bytes(&addr.bytes, addr_str) catch return false;
        const checksummed = addressToChecksumHex(addr);
        // Compare without 0x prefix
        return std.mem.eql(u8, checksummed[2..], addr_str);
    }
}

pub fn areAddressesEqual(a: []const u8, b: []const u8) !bool {
    if (!isValidAddress(a) or !isValidAddress(b))
        return error.InvalidAddress;

    var addr_a: Address = undefined;
    var addr_b: Address = undefined;

    const hex_a = if (starts_with(u8, a, "0x") or starts_with(u8, a, "0X")) a[2..] else a;
    const hex_b = if (starts_with(u8, b, "0x") or starts_with(u8, b, "0X")) b[2..] else b;

    _ = try hex_to_bytes(&addr_a.bytes, hex_a);
    _ = try hex_to_bytes(&addr_b.bytes, hex_b);

    return std.mem.eql(u8, &addr_a.bytes, &addr_b.bytes);
}

pub fn calculateCreateAddress(allocator: std.mem.Allocator, creator: Address, nonce: u64) CalculateAddressError!Address {
    _ = allocator;

    // RLP([20-byte creator, minimal-BE u64 nonce]) is at most 31 bytes:
    //   list prefix (1B) + 0x94 (1B) + address (20B) + nonce RLP (1..9B).
    // Stack-encoding avoids ArrayList + generic RLP heap allocations.
    var buf: [32]u8 = undefined;
    buf[1] = 0x80 + 20;
    @memcpy(buf[2..22], &creator.bytes);

    var end: usize = 22;
    if (nonce == 0) {
        buf[end] = 0x80;
        end += 1;
    } else if (nonce < 0x80) {
        buf[end] = @intCast(nonce);
        end += 1;
    } else {
        var nonce_bytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &nonce_bytes, nonce, .big);
        const leading_zeros: usize = @intCast(@clz(nonce) / 8);
        const nonce_len: usize = 8 - leading_zeros;
        buf[end] = @intCast(0x80 + nonce_len);
        end += 1;
        @memcpy(buf[end .. end + nonce_len], nonce_bytes[leading_zeros..8]);
        end += nonce_len;
    }

    const payload_len: usize = end - 1;
    buf[0] = @intCast(0xc0 + payload_len);

    var hash: [32]u8 = undefined;
    Keccak256.hash(buf[0..end], &hash, .{});

    var address: Address = undefined;
    @memcpy(&address.bytes, hash[12..32]);

    return address;
}

pub fn calculateCreate2Address(allocator: std.mem.Allocator, creator: Address, salt: u256, init_code: []const u8) CalculateCreate2AddressError!Address {
    _ = allocator;

    // First hash the init code
    var code_hash: [32]u8 = undefined;
    Keccak256.hash(init_code, &code_hash, .{});

    // 0xff (1B) ++ creator (20B) ++ salt (32B BE) ++ keccak256(init_code) (32B) = 85B
    var data: [85]u8 = undefined;
    data[0] = 0xff;
    @memcpy(data[1..21], &creator.bytes);
    std.mem.writeInt(u256, data[21..53], salt, .big);
    @memcpy(data[53..85], &code_hash);

    var hash: [32]u8 = undefined;
    Keccak256.hash(&data, &hash, .{});

    var address: Address = undefined;
    @memcpy(&address.bytes, hash[12..32]);

    return address;
}

// Convenience function for CREATE address calculation
pub fn getContractAddress(allocator: std.mem.Allocator, creator: Address, nonce: u64) CalculateAddressError!Address {
    return calculateCreateAddress(allocator, creator, nonce);
}

// Convenience function for CREATE2 address calculation without allocator
// Expects pre-hashed init code
pub fn getCreate2Address(creator: Address, salt: [32]u8, init_code_hash: [32]u8) Address {
    // Build the data to hash: 0xff ++ creator ++ salt ++ init_code_hash
    var data: [85]u8 = undefined;
    data[0] = 0xff;
    @memcpy(data[1..21], &creator.bytes);
    @memcpy(data[21..53], &salt);
    @memcpy(data[53..85], &init_code_hash);

    // Hash the data
    var hash: [32]u8 = undefined;
    Keccak256.hash(&data, &hash, .{});

    // Take last 20 bytes as address
    var address: Address = undefined;
    @memcpy(&address.bytes, hash[12..32]);

    return address;
}

test "PublicKey.fromHex" {
    const serialized = "0x048318535b54105d4a7aae60c08fc45f9687181b4fdfc625bd1a753fa7397fed753547f11ca8696646f2f3acb08e31016afac23e630c5d11f59f61fef57b0d2aa5";
    const public_key = try PublicKey.fromHex(serialized);

    try std.testing.expectEqual(@as(u8, 0x04), public_key.prefix);

    const expected_x = [_]u8{ 0x83, 0x18, 0x53, 0x5b, 0x54, 0x10, 0x5d, 0x4a, 0x7a, 0xae, 0x60, 0xc0, 0x8f, 0xc4, 0x5f, 0x96, 0x87, 0x18, 0x1b, 0x4f, 0xdf, 0xc6, 0x25, 0xbd, 0x1a, 0x75, 0x3f, 0xa7, 0x39, 0x7f, 0xed, 0x75 };
    try std.testing.expectEqualSlices(u8, &expected_x, &public_key.x);

    const expected_y = [_]u8{ 0x35, 0x47, 0xf1, 0x1c, 0xa8, 0x69, 0x66, 0x46, 0xf2, 0xf3, 0xac, 0xb0, 0x8e, 0x31, 0x01, 0x6a, 0xfa, 0xc2, 0x3e, 0x63, 0x0c, 0x5d, 0x11, 0xf5, 0x9f, 0x61, 0xfe, 0xf5, 0x7b, 0x0d, 0x2a, 0xa5 };
    try std.testing.expectEqualSlices(u8, &expected_y, &public_key.y);
}

test "Address - checksumAddress" {
    const test_cases = [_]struct {
        input: []const u8,
        expected: []const u8,
    }{
        .{
            .input = "0xa0cf798816d4b9b9866b5330eea46a18382f251e",
            .expected = "0xA0Cf798816D4b9b9866b5330EEa46a18382f251e",
        },
        .{
            .input = "0xf39fd6e51aad88f6f4ce6ab8827279cfffb92266",
            .expected = "0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266",
        },
        .{
            .input = "0x70997970c51812dc3a010c7d01b50e0d17dc79c8",
            .expected = "0x70997970C51812dc3A010C7d01b50e0d17dc79C8",
        },
    };

    for (test_cases) |tc| {
        var addr: Address = undefined;
        _ = try hex_to_bytes(&addr.bytes, tc.input[2..]);

        const checksummed = addressToChecksumHex(addr);

        try std.testing.expectEqualStrings(tc.expected, &checksummed);
    }
}

test "Address - fromPublicKey" {
    const serialized = "0x048318535b54105d4a7aae60c08fc45f9687181b4fdfc625bd1a753fa7397fed753547f11ca8696646f2f3acb08e31016afac23e630c5d11f59f61fef57b0d2aa5";
    const public_key = try PublicKey.fromHex(serialized);

    const addr = addressFromPublicKey(public_key);

    var expected_addr: Address = undefined;
    _ = try hex_to_bytes(&expected_addr.bytes, "f39fd6e51aad88f6f4ce6ab8827279cfffb92266");

    try std.testing.expectEqualSlices(u8, &expected_addr.bytes, &addr.bytes);

    const addr_checksum = toChecksummed(addr);
    const expected_checksum = "0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266";

    try std.testing.expectEqualStrings(expected_checksum, &addr_checksum);
}

test "Address - validation" {
    try std.testing.expect(isValidAddress("0xa0cf798816d4b9b9866b5330eea46a18382f251e"));
    try std.testing.expect(isValidAddress("0xA0Cf798816D4b9b9866b5330EEa46a18382f251e"));

    try std.testing.expect(!isValidAddress("x"));
    try std.testing.expect(!isValidAddress("0xa"));
    try std.testing.expect(!isValidAddress("0xa5cc3c03994db5b0d9a5eEdD10Cabab0813678az"));
    try std.testing.expect(!isValidAddress("0xa5cc3c03994db5b0d9a5eEdD10Cabab0813678aff"));
    try std.testing.expect(!isValidAddress("a5cc3c03994db5b0d9a5eEdD10Cabab0813678a"));

    try std.testing.expect(isValidChecksumAddress("0xA0Cf798816D4b9b9866b5330EEa46a18382f251e"));
    try std.testing.expect(!isValidChecksumAddress("0xa0cf798816d4b9b9866b5330eea46a18382f251e"));
    try std.testing.expect(!isValidChecksumAddress("0xA0CF798816D4B9B9866B5330EEA46A18382F251E"));
}

test "Address - equality" {
    try std.testing.expect(try areAddressesEqual("0xa5cc3c03994db5b0d9a5eEdD10Cabab0813678ac", "0xa5cc3c03994DB5b0d9A5eEdD10CabaB0813678AC"));

    try std.testing.expect(try areAddressesEqual("0xa0cf798816d4b9b9866b5330eea46a18382f251e", "0xA0Cf798816D4b9b9866b5330EEa46a18382f251e"));

    try std.testing.expect(try areAddressesEqual("0xa5cc3c03994db5b0d9a5eEdD10Cabab0813678ac", "0xa5cc3c03994db5b0d9a5eEdD10Cabab0813678ac"));

    try std.testing.expect(!try areAddressesEqual("0xa0cf798816d4b9b9866b5330eea46a18382f251e", "0xA0Cf798816D4b9b9866b5330EEa46a18382f251f"));

    try std.testing.expectError(error.InvalidAddress, areAddressesEqual("0xa5cc3c03994db5b0d9a5eEdD10Cabab0813678az", "0xa5cc3c03994db5b0d9a5eEdD10Cabab0813678ac"));

    try std.testing.expectError(error.InvalidAddress, areAddressesEqual("0xa5cc3c03994db5b0d9a5eEdD10Cabab0813678ac", "0xa5cc3c03994db5b0d9a5eEdD10Cabab0813678aff"));
}

test "Address - equality with and without 0x prefix" {
    // Same address, one with 0x prefix and one without, must be equal.
    try std.testing.expect(try areAddressesEqual("0xa5cc3c03994db5b0d9a5eEdD10Cabab0813678ac", "a5cc3c03994db5b0d9a5eEdD10Cabab0813678ac"));

    try std.testing.expect(try areAddressesEqual("a5cc3c03994db5b0d9a5eEdD10Cabab0813678ac", "0xa5cc3c03994db5b0d9a5eEdD10Cabab0813678ac"));

    // Both prefix-less, same bytes.
    try std.testing.expect(try areAddressesEqual("a0cf798816d4b9b9866b5330eea46a18382f251e", "A0Cf798816D4b9b9866b5330EEa46a18382f251e"));

    // Prefix-less differing addresses remain unequal.
    try std.testing.expect(!try areAddressesEqual("a0cf798816d4b9b9866b5330eea46a18382f251e", "0xa0cf798816d4b9b9866b5330eea46a18382f251f"));
}

test "contract address generation - CREATE" {
    const allocator = std.testing.allocator;
    // Known CREATE vector, independently checked with viem 2.49.3.
    const deployer = try fromHex("0x6ac7ea33f8831ea9dcc53393aaa88b25a785dbf0");
    const nonce: u64 = 0;

    const addr = try getContractAddress(allocator, deployer, nonce);
    const expected = try fromHex("0xcd234a471b72ba2f1ccf0a70fcaba648a5eecd8d");
    try std.testing.expectEqual(expected, addr);
}

test "contract address generation - CREATE with nonce 1" {
    const allocator = std.testing.allocator;
    // Known CREATE vector, independently checked with viem 2.49.3.
    const deployer = try fromHex("0x6ac7ea33f8831ea9dcc53393aaa88b25a785dbf0");
    const nonce: u64 = 1;

    const addr = try getContractAddress(allocator, deployer, nonce);
    const expected = try fromHex("0x343c43a37d37dff08ae8c4a11544c718abb4fcf8");
    try std.testing.expectEqual(expected, addr);
}

test "contract address generation - CREATE multiple nonces" {
    const allocator = std.testing.allocator;
    // Known CREATE vector, independently checked with viem 2.49.3.
    const deployer = try fromHex("0x6ac7ea33f8831ea9dcc53393aaa88b25a785dbf0");

    const test_cases = [_]struct {
        nonce: u64,
        expected: []const u8,
    }{
        .{ .nonce = 0, .expected = "0xcd234a471b72ba2f1ccf0a70fcaba648a5eecd8d" },
        .{ .nonce = 1, .expected = "0x343c43a37d37dff08ae8c4a11544c718abb4fcf8" },
        .{ .nonce = 2, .expected = "0xf778b86fa74e846c4f0a1fbd1335fe81c00a0c91" },
        .{ .nonce = 3, .expected = "0xfffd933a0bc612844eaf0c6fe3e5b8e9b6c1d19c" },
    };

    for (test_cases) |tc| {
        const addr = try getContractAddress(allocator, deployer, tc.nonce);
        const expected = try fromHex(tc.expected);
        try std.testing.expectEqual(expected, addr);
    }
}

test "contract address generation - CREATE2" {
    const deployer = try fromHex("0x0000000000000000000000000000000000000000");
    const salt = @as([32]u8, @splat(0));
    // EIP-1014 example 0 uses init code 0x00, not a zero code hash.
    var init_code_hash: [32]u8 = undefined;
    Keccak256.hash(&.{0x00}, &init_code_hash, .{});

    const addr = getCreate2Address(deployer, salt, init_code_hash);
    const expected = try fromHex("0x4d1a2e2bb4f88f0250f26ffff098b0b30b26bf38");
    try std.testing.expectEqual(expected, addr);
}

test "contract address generation - CREATE2 deterministic" {
    const deployer = try fromHex("0xdeadbeefdeadbeefdeadbeefdeadbeefdeadbeef");
    const salt: [32]u8 = .{ 0x12, 0x34, 0x56, 0x78 } ++ @as([28]u8, @splat(0));
    const init_code_hash: [32]u8 = .{ 0xab, 0xcd, 0xef } ++ @as([29]u8, @splat(0));

    const addr = getCreate2Address(deployer, salt, init_code_hash);

    // Should generate deterministic address
    const addr2 = getCreate2Address(deployer, salt, init_code_hash);
    try std.testing.expectEqual(addr, addr2);
}

test "calculate_create_address with allocator" {
    const allocator = std.testing.allocator;
    // Known CREATE vector, independently checked with viem 2.49.3.
    const deployer = try fromHex("0x6ac7ea33f8831ea9dcc53393aaa88b25a785dbf0");

    const addr = try calculateCreateAddress(allocator, deployer, 0);
    const expected = try fromHex("0xcd234a471b72ba2f1ccf0a70fcaba648a5eecd8d");
    try std.testing.expectEqual(expected, addr);
}

test "calculate_create_address with nonce 1" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0xa0cf798816d4b9b9866b5330eea46a18382f251e");

    const addr = try calculateCreateAddress(allocator, deployer, 1);
    // Verify it's a valid address length and different from nonce 0
    try std.testing.expect(addr.bytes.len == 20);

    const addr_nonce_0 = try calculateCreateAddress(allocator, deployer, 0);
    try std.testing.expect(!std.mem.eql(u8, &addr.bytes, &addr_nonce_0.bytes));
}

test "calculate_create_address with various nonces" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");

    const nonces = [_]u64{ 0, 1, 2, 10, 255, 256, 65535, 65536, 16777215, 16777216 };

    for (nonces) |nonce| {
        const addr = try calculateCreateAddress(allocator, deployer, nonce);
        try std.testing.expect(addr.bytes.len == 20);
    }
}

test "calculate_create_address deterministic with same inputs" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");
    const nonce: u64 = 42;

    const addr1 = try calculateCreateAddress(allocator, deployer, nonce);
    const addr2 = try calculateCreateAddress(allocator, deployer, nonce);

    try std.testing.expectEqual(addr1, addr2);
}

test "calculate_create_address different with different nonce" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");

    const addr1 = try calculateCreateAddress(allocator, deployer, 1);
    const addr2 = try calculateCreateAddress(allocator, deployer, 2);

    try std.testing.expect(!std.mem.eql(u8, &addr1.bytes, &addr2.bytes));
}

test "calculate_create_address different with different creator" {
    const allocator = std.testing.allocator;
    const nonce: u64 = 0;

    const creator1 = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");
    const creator2 = try fromHex("0x8ba1f109551bd432803012645ac136ddd64dba72");

    const addr1 = try calculateCreateAddress(allocator, creator1, nonce);
    const addr2 = try calculateCreateAddress(allocator, creator2, nonce);

    try std.testing.expect(!std.mem.eql(u8, &addr1.bytes, &addr2.bytes));
}

test "calculate_create_address with maximum nonce" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");
    const max_nonce = std.math.maxInt(u64);

    const addr = try calculateCreateAddress(allocator, deployer, max_nonce);
    try std.testing.expect(addr.bytes.len == 20);
}

test "calculate_create_address with zero address creator" {
    const allocator = std.testing.allocator;
    const zero_address = try fromHex("0x0000000000000000000000000000000000000000");

    const addr1 = try calculateCreateAddress(allocator, zero_address, 0);
    const addr2 = try calculateCreateAddress(allocator, zero_address, 1);

    try std.testing.expect(addr1.bytes.len == 20);
    try std.testing.expect(addr2.bytes.len == 20);
    try std.testing.expect(!std.mem.eql(u8, &addr1.bytes, &addr2.bytes));
}

test "calculate_create_address with maximum address creator" {
    const allocator = std.testing.allocator;
    const max_address = try fromHex("0xffffffffffffffffffffffffffffffffffffffff");

    const addr = try calculateCreateAddress(allocator, max_address, 0);
    try std.testing.expect(addr.bytes.len == 20);
}

test "calculate_create_address nonce encoding edge cases" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");

    // Test boundary values for nonce encoding
    const boundary_nonces = [_]u64{
        0, // Empty bytes
        1, // Single byte
        127, // Max single byte without high bit
        128, // First two-byte value
        255, // Max single byte
        256, // First true two-byte value
        65535, // Max two bytes
        65536, // First three-byte value
        16777215, // Max three bytes
        16777216, // First four-byte value
    };

    for (boundary_nonces) |nonce| {
        const addr = try calculateCreateAddress(allocator, deployer, nonce);
        try std.testing.expect(addr.bytes.len == 20);
    }
}

test "calculate_create_address sequential nonces produce different addresses" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");

    var prev_addr: ?Address = null;
    var nonce: u64 = 0;

    while (nonce < 10) : (nonce += 1) {
        const addr = try calculateCreateAddress(allocator, deployer, nonce);

        if (prev_addr) |prev| {
            try std.testing.expect(!std.mem.eql(u8, &prev.bytes, &addr.bytes));
        }

        prev_addr = addr;
    }
}

test "calculate_create2_address with allocator" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x0000000000000000000000000000000000000000");
    const salt: u256 = 0;
    const init_code: []const u8 = "";

    const addr = try calculateCreate2Address(allocator, deployer, salt, init_code);

    // Hash of empty init code
    var expected_hash: [32]u8 = undefined;
    Keccak256.hash(init_code, &expected_hash, .{});

    var salt_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &salt_bytes, salt, .big);
    const expected_addr = getCreate2Address(deployer, salt_bytes, expected_hash);
    try std.testing.expectEqual(expected_addr, addr);
}

test "calculate_create2_address with non-zero salt" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x0000000000000000000000000000000000000000");
    const salt: u256 = 0x123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0;
    const init_code: []const u8 = "";

    const addr = try calculateCreate2Address(allocator, deployer, salt, init_code);

    var expected_hash: [32]u8 = undefined;
    Keccak256.hash(init_code, &expected_hash, .{});

    var salt_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &salt_bytes, salt, .big);
    const expected_addr = getCreate2Address(deployer, salt_bytes, expected_hash);
    try std.testing.expectEqual(expected_addr, addr);
}

test "calculate_create2_address with non-zero address and salt" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");
    const salt: u256 = 0x00000000000000000000000000000000000000000000000000000000cafebabe;
    const init_code: []const u8 = "";

    const addr = try calculateCreate2Address(allocator, deployer, salt, init_code);

    var expected_hash: [32]u8 = undefined;
    Keccak256.hash(init_code, &expected_hash, .{});

    var salt_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &salt_bytes, salt, .big);
    const expected_addr = getCreate2Address(deployer, salt_bytes, expected_hash);
    try std.testing.expectEqual(expected_addr, addr);
}

test "calculate_create2_address with init code" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x0000000000000000000000000000000000000000");
    const salt: u256 = 0;
    const init_code = [_]u8{ 0x60, 0x80, 0x60, 0x40, 0x52 }; // Simple bytecode

    const addr = try calculateCreate2Address(allocator, deployer, salt, &init_code);

    var expected_hash: [32]u8 = undefined;
    Keccak256.hash(&init_code, &expected_hash, .{});

    var salt_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &salt_bytes, salt, .big);
    const expected_addr = getCreate2Address(deployer, salt_bytes, expected_hash);
    try std.testing.expectEqual(expected_addr, addr);
}

test "calculate_create2_address with complex init code" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");
    const salt: u256 = 0xdeadbeefcafebabe0123456789abcdef0123456789abcdef0123456789abcdef;
    const init_code = [_]u8{
        0x60, 0x80, 0x60, 0x40, 0x52, 0x34, 0x80, 0x15, 0x61, 0x00, 0x1b,
        0x57, 0x60, 0x00, 0x80, 0xfd, 0x5b, 0x50, 0x60, 0x40, 0x51, 0x80,
    }; // More complex bytecode

    const addr = try calculateCreate2Address(allocator, deployer, salt, &init_code);

    var expected_hash: [32]u8 = undefined;
    Keccak256.hash(&init_code, &expected_hash, .{});

    var salt_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &salt_bytes, salt, .big);
    const expected_addr = getCreate2Address(deployer, salt_bytes, expected_hash);
    try std.testing.expectEqual(expected_addr, addr);
}

test "calculate_create2_address maximum salt value" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0xffffffffffffffffffffffffffffffffffffffff");
    const salt: u256 = std.math.maxInt(u256);
    const init_code: []const u8 = "";

    const addr = try calculateCreate2Address(allocator, deployer, salt, init_code);

    var expected_hash: [32]u8 = undefined;
    Keccak256.hash(init_code, &expected_hash, .{});

    var salt_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &salt_bytes, salt, .big);
    const expected_addr = getCreate2Address(deployer, salt_bytes, expected_hash);
    try std.testing.expectEqual(expected_addr, addr);
}

test "calculate_create2_address deterministic with same inputs" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");
    const salt: u256 = 0x123456789abcdef0;
    const init_code = [_]u8{ 0x60, 0x00, 0x60, 0x00, 0x60, 0x00, 0x60, 0x00, 0x60, 0x00, 0xf0 };

    const addr1 = try calculateCreate2Address(allocator, deployer, salt, &init_code);
    const addr2 = try calculateCreate2Address(allocator, deployer, salt, &init_code);

    try std.testing.expectEqual(addr1, addr2);
}

test "calculate_create2_address different with different salt" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");
    const init_code = [_]u8{ 0x60, 0x00 };

    const addr1 = try calculateCreate2Address(allocator, deployer, 0x1, &init_code);
    const addr2 = try calculateCreate2Address(allocator, deployer, 0x2, &init_code);

    try std.testing.expect(!std.mem.eql(u8, &addr1.bytes, &addr2.bytes));
}

test "calculate_create2_address different with different deployer" {
    const allocator = std.testing.allocator;
    const salt: u256 = 0x123456789abcdef0;
    const init_code = [_]u8{ 0x60, 0x00 };

    const deployer1 = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");
    const deployer2 = try fromHex("0x8ba1f109551bd432803012645ac136ddd64dba72");

    const addr1 = try calculateCreate2Address(allocator, deployer1, salt, &init_code);
    const addr2 = try calculateCreate2Address(allocator, deployer2, salt, &init_code);

    try std.testing.expect(!std.mem.eql(u8, &addr1.bytes, &addr2.bytes));
}

test "calculate_create2_address different with different init code" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");
    const salt: u256 = 0x123456789abcdef0;

    const init_code1 = [_]u8{ 0x60, 0x00 };
    const init_code2 = [_]u8{ 0x60, 0x01 };

    const addr1 = try calculateCreate2Address(allocator, deployer, salt, &init_code1);
    const addr2 = try calculateCreate2Address(allocator, deployer, salt, &init_code2);

    try std.testing.expect(!std.mem.eql(u8, &addr1.bytes, &addr2.bytes));
}

test "calculate_create2_address with large init code" {
    const allocator = std.testing.allocator;
    const deployer = try fromHex("0x742d35Cc6632C0532925a3b8D39c0E6cfC8C74E4");
    const salt: u256 = 0xdeadbeef;

    var large_init_code: [1024]u8 = undefined;
    for (&large_init_code, 0..) |*byte, i| {
        byte.* = @intCast(i % 256);
    }

    const addr = try calculateCreate2Address(allocator, deployer, salt, &large_init_code);

    var expected_hash: [32]u8 = undefined;
    Keccak256.hash(&large_init_code, &expected_hash, .{});

    var salt_bytes: [32]u8 = undefined;
    std.mem.writeInt(u256, &salt_bytes, salt, .big);
    const expected_addr = getCreate2Address(deployer, salt_bytes, expected_hash);
    try std.testing.expectEqual(expected_addr, addr);
}

test "Address - fromBytes with invalid lengths" {
    const too_short = @as([19]u8, @splat(0x01));
    const result1 = fromBytes(&too_short);
    try std.testing.expectError(error.InvalidAddressLength, result1);

    const too_long = @as([21]u8, @splat(0x01));
    const result2 = fromBytes(&too_long);
    try std.testing.expectError(error.InvalidAddressLength, result2);

    const empty = [_]u8{};
    const result3 = fromBytes(&empty);
    try std.testing.expectError(error.InvalidAddressLength, result3);

    const valid = @as([20]u8, @splat(0x01));
    const result4 = try fromBytes(&valid);
    try std.testing.expectEqual(@as(usize, 20), result4.bytes.len);
}

test "Address - toU256 and fromU256 conversions" {
    const zero_addr = zero();
    const zero_u256 = toU256(zero_addr);
    try std.testing.expectEqual(@as(u256, 0), zero_u256);

    const zero_back = fromU256(zero_u256);
    try std.testing.expectEqual(zero_addr, zero_back);

    const test_addr = try fromHex("0xa0cf798816d4b9b9866b5330eea46a18382f251e");
    const test_u256 = toU256(test_addr);
    const test_back = fromU256(test_u256);
    try std.testing.expectEqual(test_addr, test_back);

    const max_u256: u256 = (@as(u256, 1) << 160) - 1;
    const max_addr = fromU256(max_u256);
    const max_u256_back = toU256(max_addr);
    try std.testing.expectEqual(max_u256, max_u256_back);

    const overflow_u256: u256 = (@as(u256, 1) << 160);
    const overflow_addr = fromU256(overflow_u256);
    try std.testing.expectEqual(zero_addr, overflow_addr);
}

test "Address - isZero function" {
    const zero_addr = zero();
    try std.testing.expect(isZero(zero_addr));

    const zero_addr_const = ZERO_ADDRESS;
    try std.testing.expect(isZero(zero_addr_const));

    const non_zero = try fromHex("0xa0cf798816d4b9b9866b5330eea46a18382f251e");
    try std.testing.expect(!isZero(non_zero));

    const almost_zero = try fromHex("0x0000000000000000000000000000000000000001");
    try std.testing.expect(!isZero(almost_zero));
}

test "Address - formatWithCase function" {
    const test_addr = try fromHex("0xabcdef0123456789abcdef0123456789abcdef01");

    const lower = formatWithCase(test_addr, false);
    try std.testing.expectEqualStrings("0xabcdef0123456789abcdef0123456789abcdef01", &lower);

    const upper = formatWithCase(test_addr, true);
    try std.testing.expectEqualStrings("0xABCDEF0123456789ABCDEF0123456789ABCDEF01", &upper);

    const zero_lower = formatWithCase(zero(), false);
    try std.testing.expectEqualStrings("0x0000000000000000000000000000000000000000", &zero_lower);

    const zero_upper = formatWithCase(zero(), true);
    try std.testing.expectEqualStrings("0x0000000000000000000000000000000000000000", &zero_upper);
}

test "Address - fromHex error cases" {
    const too_short = "0x1234";
    const result1 = fromHex(too_short);
    try std.testing.expectError(error.InvalidHexFormat, result1);

    const too_long = "0x" ++ &@as([50]u8, @splat('a'));
    const result2 = fromHex(too_long);
    try std.testing.expectError(error.InvalidHexFormat, result2);

    // Prefix-less addresses are accepted, but still require exactly 40 digits.
    const no_prefix = "a0cf798816d4b9b9866b5330eea46a18382f251";
    const result3 = fromHex(no_prefix);
    try std.testing.expectError(error.InvalidHexFormat, result3);

    const invalid_char = "0xa0cf798816d4b9b9866b5330eea46a18382f251g";
    const result4 = fromHex(invalid_char);
    try std.testing.expectError(error.InvalidHexString, result4);

    const odd_length = "0xa0cf798816d4b9b9866b5330eea46a18382f251";
    const result5 = fromHex(odd_length);
    try std.testing.expectError(error.InvalidHexFormat, result5);
}

test "PublicKey - fromHex error cases" {
    const too_short = "0x04";
    const result1 = PublicKey.fromHex(too_short);
    try std.testing.expectError(error.InvalidPublicKeyLength, result1);

    const no_prefix = "048318535b54105d4a7aae60c08fc45f9687181b4fdfc625bd1a753fa7397fed753547f11ca8696646f2f3acb08e31016afac23e630c5d11f59f61fef57b0d2aa5";
    const result2 = PublicKey.fromHex(no_prefix);
    try std.testing.expectError(error.InvalidPublicKeyFormat, result2);

    const wrong_prefix = "0x028318535b54105d4a7aae60c08fc45f9687181b4fdfc625bd1a753fa7397fed753547f11ca8696646f2f3acb08e31016afac23e630c5d11f59f61fef57b0d2aa5";
    const result3 = PublicKey.fromHex(wrong_prefix);
    try std.testing.expectError(error.InvalidPublicKeyPrefix, result3);

    const invalid_char = "0x048318535b54105d4a7aae60c08fc45f9687181b4fdfc625bd1a753fa7397fed753547f11ca8696646f2f3acb08e31016afac23e630c5d11f59f61fef57b0d2aag";
    const result4 = PublicKey.fromHex(invalid_char);
    try std.testing.expectError(error.InvalidHexString, result4);

    const odd_length = "0x048318535b54105d4a7aae60c08fc45f9687181b4fdfc625bd1a753fa7397fed753547f11ca8696646f2f3acb08e31016afac23e630c5d11f59f61fef57b0d2aa";
    const result5 = PublicKey.fromHex(odd_length);
    try std.testing.expectError(error.InvalidPublicKeyLength, result5);
}

test "Address - equals and eql functions" {
    const addr1 = try fromHex("0xa0cf798816d4b9b9866b5330eea46a18382f251e");
    const addr2 = try fromHex("0xa0cf798816d4b9b9866b5330eea46a18382f251e");
    const addr3 = try fromHex("0xf39fd6e51aad88f6f4ce6ab8827279cfffb92266");

    try std.testing.expect(equals(addr1, addr2));
    try std.testing.expect(eql(addr1, addr2));
    try std.testing.expect(!equals(addr1, addr3));
    try std.testing.expect(!eql(addr1, addr3));

    try std.testing.expect(equals(zero(), zero()));
    try std.testing.expect(eql(ZERO_ADDRESS, ZERO));
}

test "Address - fromBase64" {
    const allocator = std.testing.allocator;

    // "0x742d35cc6634c0532925a3b844bc9e7595f251e3" as base64
    const addr = try fromBase64(allocator, "dC01zGY0wFMpJaO4RLyedZXyUeM=");
    try std.testing.expect(addr.bytes[0] == 0x74);
    try std.testing.expect(addr.bytes[1] == 0x2d);

    // Zero address
    const zero_addr = try fromBase64(allocator, "AAAAAAAAAAAAAAAAAAAAAAAAAAA=");
    try std.testing.expect(isZero(zero_addr));

    // Max address
    const max_addr = try fromBase64(allocator, "//////////////////////////8=");
    try std.testing.expect(max_addr.bytes[0] == 0xff);
    try std.testing.expect(max_addr.bytes[19] == 0xff);
}

test "Address - fromBase64 invalid length" {
    const allocator = std.testing.allocator;

    // Too short
    const short_result = fromBase64(allocator, "AAAAAAAAAA==");
    try std.testing.expectError(error.InvalidAddressLength, short_result);

    // Too long
    const long_result = fromBase64(allocator, "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=");
    try std.testing.expectError(error.InvalidAddressLength, long_result);
}

test "Address - clone" {
    const addr1 = try fromHex("0x742d35Cc6634C0532925a3b844Bc9e7595f251e3");
    const addr2 = clone(addr1);

    try std.testing.expect(equals(addr1, addr2));

    // Verify independence
    var addr3 = clone(addr1);
    addr3.bytes[0] = 0xff;
    try std.testing.expect(!equals(addr1, addr3));
}

test "Address - toBytes" {
    const addr = try fromHex("0x742d35Cc6634C0532925a3b844Bc9e7595f251e3");
    const bytes = toBytes(addr);

    try std.testing.expect(bytes.len == 20);
    try std.testing.expect(bytes[0] == 0x74);
    try std.testing.expect(bytes[19] == 0xe3);
}

test "Address - fromAbiEncoded rejects non-zero padding" {
    // Regression: the 12 padding bytes were ignored, so dirty words decoded
    // to an address instead of failing (TS fromAbiEncoded rejects them).
    const addr = try fromHex("0x742d35Cc6634C0532925a3b844Bc9e7595f251e3");
    const word = toAbiEncoded(addr);
    try std.testing.expect(equals(addr, try fromAbiEncoded(&word)));

    var i: usize = 0;
    while (i < 12) : (i += 1) {
        var dirty = word;
        dirty[i] = 0x01;
        try std.testing.expectError(error.InvalidAbiEncodedPadding, fromAbiEncoded(&dirty));
    }
    var high: [32]u8 = @as([32]u8, @splat(0xff));
    try std.testing.expectError(error.InvalidAbiEncodedPadding, fromAbiEncoded(&high));
    @memset(high[0..12], 0);
    const max = try fromAbiEncoded(&high);
    try std.testing.expectEqualSlices(u8, &(@as([20]u8, @splat(0xff))), &max.bytes);
    try std.testing.expectError(error.InvalidAbiEncodedLength, fromAbiEncoded(word[0..31]));
}

test "Address - is type guard" {
    const addr = try fromHex("0x742d35Cc6634C0532925a3b844Bc9e7595f251e3");
    try std.testing.expect(is(addr));

    const zero_addr = zero();
    try std.testing.expect(is(zero_addr));
}

test "Address - toHex function" {
    const test_addr = try fromHex("0xa0cf798816d4b9b9866b5330eea46a18382f251e");
    const hex_result = toHex(test_addr);
    try std.testing.expectEqualStrings("0xa0cf798816d4b9b9866b5330eea46a18382f251e", &hex_result);

    const zero_hex = toHex(zero());
    try std.testing.expectEqualStrings("0x0000000000000000000000000000000000000000", &zero_hex);
}

test "Address - toChecksummed function" {
    const test_addr = try fromHex("0xa0cf798816d4b9b9866b5330eea46a18382f251e");
    const checksum = toChecksummed(test_addr);
    try std.testing.expectEqualStrings("0xA0Cf798816D4b9b9866b5330EEa46a18382f251e", &checksum);

    const zero_checksum = toChecksummed(zero());
    try std.testing.expectEqualStrings("0x0000000000000000000000000000000000000000", &zero_checksum);
}

test "Address - EIP-1191 chain checksums" {
    // The same address on Ethereum, RSK Mainnet, and RSK Testnet.
    const eth = "0x27b1fdb04752bbc536007a920d24acb045561c26";
    const addr = try fromHex(eth);
    try std.testing.expectEqualStrings("0x27b1FdB04752BBc536007A920D24ACB045561c26", &addr.toChecksummedWithChainId(30));
    try std.testing.expectEqualStrings("0x27B1FdB04752BbC536007a920D24acB045561C26", &addr.toChecksummedWithChainId(31));
    try std.testing.expectEqualStrings(eth, &addr.toChecksummedWithChainId(1));
    try std.testing.expectEqualStrings(eth, &addr.toChecksummedWithChainId(1337));
    try std.testing.expectEqualStrings(eth, &addr.toChecksummed());
}

test "Address - sortAddresses" {
    const allocator = std.testing.allocator;

    const addr1 = try fromHex("0x0000000000000000000000000000000000000001");
    const addr2 = try fromHex("0x0000000000000000000000000000000000000002");
    const addr3 = try fromHex("0x0000000000000000000000000000000000000003");

    const addresses = [_]Address{ addr3, addr1, addr2 };
    const sorted = try sortAddresses(allocator, &addresses);
    defer allocator.free(sorted);

    try std.testing.expect(equals(sorted[0], addr1));
    try std.testing.expect(equals(sorted[1], addr2));
    try std.testing.expect(equals(sorted[2], addr3));
}

test "Address - sortAddresses empty" {
    const allocator = std.testing.allocator;
    const addresses = [_]Address{};
    const sorted = try sortAddresses(allocator, &addresses);
    try std.testing.expect(sorted.len == 0);
}

test "Address - sortAddresses single" {
    const allocator = std.testing.allocator;
    const addr = try fromHex("0x0000000000000000000000000000000000000001");
    const addresses = [_]Address{addr};
    const sorted = try sortAddresses(allocator, &addresses);
    defer allocator.free(sorted);

    try std.testing.expect(sorted.len == 1);
    try std.testing.expect(equals(sorted[0], addr));
}

test "Address - deduplicateAddresses" {
    const allocator = std.testing.allocator;

    const addr1 = try fromHex("0x0000000000000000000000000000000000000001");
    const addr2 = try fromHex("0x0000000000000000000000000000000000000002");
    const addr3 = try fromHex("0x0000000000000000000000000000000000000001");

    const addresses = [_]Address{ addr1, addr2, addr3 };
    const unique = try deduplicateAddresses(allocator, &addresses);
    defer allocator.free(unique);

    try std.testing.expect(unique.len == 2);
    try std.testing.expect(equals(unique[0], addr1));
    try std.testing.expect(equals(unique[1], addr2));
}

test "Address - deduplicateAddresses empty" {
    const allocator = std.testing.allocator;
    const addresses = [_]Address{};
    const unique = try deduplicateAddresses(allocator, &addresses);
    try std.testing.expect(unique.len == 0);
}

test "Address - deduplicateAddresses no duplicates" {
    const allocator = std.testing.allocator;

    const addr1 = try fromHex("0x0000000000000000000000000000000000000001");
    const addr2 = try fromHex("0x0000000000000000000000000000000000000002");

    const addresses = [_]Address{ addr1, addr2 };
    const unique = try deduplicateAddresses(allocator, &addresses);
    defer allocator.free(unique);

    try std.testing.expect(unique.len == 2);
}

test "Address - deduplicateAddresses all duplicates" {
    const allocator = std.testing.allocator;

    const addr = try fromHex("0x0000000000000000000000000000000000000001");
    const addresses = [_]Address{ addr, addr, addr };
    const unique = try deduplicateAddresses(allocator, &addresses);
    defer allocator.free(unique);

    try std.testing.expect(unique.len == 1);
    try std.testing.expect(equals(unique[0], addr));
}
