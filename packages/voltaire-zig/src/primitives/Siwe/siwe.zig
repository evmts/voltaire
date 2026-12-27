const std = @import("std");
const testing = std.testing;
const address = @import("../Address/address.zig");
const crypto_pkg = @import("crypto");
const hash_mod = crypto_pkg.Hash;
const secp256k1 = crypto_pkg.secp256k1;
const hex = @import("../Hex/Hex.zig");
const Address = address.Address;
const Allocator = std.mem.Allocator;

// SIWE error types
pub const SiweError = error{
    EmptyDomain,
    EmptyUri,
    InvalidVersion,
    EmptyNonce,
    InvalidIssuedAt,
    InvalidExpirationTime,
    InvalidNotBefore,
    InvalidFormat,
    OutOfMemory,
};

// Sign-In with Ethereum (EIP-4361) Message
pub const SiweMessage = struct {
    domain: []const u8,
    address: Address,
    statement: ?[]const u8,
    uri: []const u8,
    version: []const u8,
    chain_id: u64,
    nonce: []const u8,
    issued_at: []const u8,
    expiration_time: ?[]const u8,
    not_before: ?[]const u8,
    request_id: ?[]const u8,
    resources: ?[]const []const u8,

    /// Free a message returned by parseSiweMessage. Only valid when every
    /// string field (and resources) was allocated with `allocator`.
    pub fn deinit(self: *const SiweMessage, allocator: Allocator) void {
        allocator.free(self.domain);
        if (self.statement) |s| allocator.free(s);
        allocator.free(self.uri);
        allocator.free(self.version);
        allocator.free(self.nonce);
        allocator.free(self.issued_at);
        if (self.expiration_time) |s| allocator.free(s);
        if (self.not_before) |s| allocator.free(s);
        if (self.request_id) |s| allocator.free(s);
        if (self.resources) |list| {
            for (list) |r| allocator.free(r);
            allocator.free(list);
        }
    }

    pub fn format(self: *const SiweMessage, allocator: Allocator) ![]u8 {
        var result = std.ArrayList(u8).empty;
        errdefer result.deinit(allocator);

        // Header
        try result.appendSlice(allocator, self.domain);
        try result.appendSlice(allocator, " wants you to sign in with your Ethereum account:\n");

        // Address (EIP-4361 requires the EIP-55 checksummed form)
        const addr_hex = address.toChecksummed(self.address);
        try result.appendSlice(allocator, &addr_hex);
        try result.appendSlice(allocator, "\n\n");

        // Statement (optional). EIP-4361 ABNF: address LF LF [ statement LF ] LF "URI: "
        if (self.statement) |stmt| {
            try result.appendSlice(allocator, stmt);
            try result.appendSlice(allocator, "\n");
        }
        try result.appendSlice(allocator, "\n");

        // URI
        try result.appendSlice(allocator, "URI: ");
        try result.appendSlice(allocator, self.uri);
        try result.appendSlice(allocator, "\n");

        // Version
        try result.appendSlice(allocator, "Version: ");
        try result.appendSlice(allocator, self.version);
        try result.appendSlice(allocator, "\n");

        // Chain ID
        try result.appendSlice(allocator, "Chain ID: ");
        try result.print(allocator, "{d}", .{self.chain_id});
        try result.appendSlice(allocator, "\n");

        // Nonce
        try result.appendSlice(allocator, "Nonce: ");
        try result.appendSlice(allocator, self.nonce);
        try result.appendSlice(allocator, "\n");

        // Issued At
        try result.appendSlice(allocator, "Issued At: ");
        try result.appendSlice(allocator, self.issued_at);

        try self.appendOptionalFields(&result, allocator);
        return result.toOwnedSlice(allocator);
    }

    fn appendOptionalFields(self: *const SiweMessage, result: *std.ArrayList(u8), allocator: Allocator) !void {
        if (self.expiration_time) |exp| {
            try result.appendSlice(allocator, "\nExpiration Time: ");
            try result.appendSlice(allocator, exp);
        }

        if (self.not_before) |nb| {
            try result.appendSlice(allocator, "\nNot Before: ");
            try result.appendSlice(allocator, nb);
        }

        if (self.request_id) |rid| {
            try result.appendSlice(allocator, "\nRequest ID: ");
            try result.appendSlice(allocator, rid);
        }

        if (self.resources) |res| {
            try result.appendSlice(allocator, "\nResources:");
            for (res) |resource| {
                try result.appendSlice(allocator, "\n- ");
                try result.appendSlice(allocator, resource);
            }
        }
    }

    pub fn validate(self: *const SiweMessage) !void {
        // Domain must not be empty
        if (self.domain.len == 0) {
            return SiweError.EmptyDomain;
        }

        // URI must be valid
        if (self.uri.len == 0) {
            return SiweError.EmptyUri;
        }

        // Version must be "1"
        if (!std.mem.eql(u8, self.version, "1")) {
            return SiweError.InvalidVersion;
        }

        // Nonce must not be empty
        if (self.nonce.len == 0) {
            return SiweError.EmptyNonce;
        }

        // Validate timestamp formats (simplified)
        if (!isValidTimestamp(self.issued_at)) {
            return SiweError.InvalidIssuedAt;
        }

        if (self.expiration_time) |exp| {
            if (!isValidTimestamp(exp)) {
                return SiweError.InvalidExpirationTime;
            }
        }

        if (self.not_before) |nb| {
            if (!isValidTimestamp(nb)) {
                return SiweError.InvalidNotBefore;
            }
        }
    }
};

fn isValidTimestamp(timestamp: []const u8) bool {
    // Simplified ISO 8601 validation
    // Format: YYYY-MM-DDTHH:MM:SSZ
    if (timestamp.len < 20) return false;
    if (timestamp[4] != '-' or timestamp[7] != '-') return false;
    if (timestamp[10] != 'T') return false;
    if (timestamp[13] != ':' or timestamp[16] != ':') return false;
    if (timestamp[timestamp.len - 1] != 'Z') return false;
    return true;
}

/// Signature type for SIWE verification
pub const Signature = struct {
    r: [32]u8,
    s: [32]u8,
    v: u8,
};

// SIWE message verification
pub fn verifySiweMessage(
    allocator: Allocator,
    message: *const SiweMessage,
    signature: Signature,
) !bool {
    // Validate message structure
    try message.validate();

    // Format message
    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    // Hash with EIP-191
    const message_hash = try hash_mod.eip191HashMessage(formatted, allocator);

    // Recover signer using secp256k1
    const pubkey_bytes = secp256k1.recoverPubkey(&message_hash, &signature.r, &signature.s, signature.v) catch {
        return false;
    };

    // Convert pubkey bytes to x, y coordinates
    const x = std.mem.readInt(u256, pubkey_bytes[0..32], .big);
    const y = std.mem.readInt(u256, pubkey_bytes[32..64], .big);

    // Get address from public key
    const recovered_address = Address.fromPublicKey(x, y);

    // Check if recovered address matches
    return std.mem.eql(u8, &recovered_address.bytes, &message.address.bytes);
}

// Parse SIWE message from string
pub fn parseSiweMessage(allocator: Allocator, text: []const u8) !SiweMessage {
    // Blank lines are significant (EIP-4361 ABNF), so split rather than tokenize
    var lines = std.mem.splitScalar(u8, text, '\n');

    // Parse header
    const header = lines.next() orelse return SiweError.InvalidFormat;
    const domain_end = std.mem.indexOf(u8, header, " wants you") orelse return SiweError.InvalidFormat;
    const domain = header[0..domain_end];

    // Parse address
    const addr_line = lines.next() orelse return SiweError.InvalidFormat;
    const addr = try address.fromHex(addr_line);

    // Blank line after address
    const blank = lines.next() orelse return SiweError.InvalidFormat;
    if (blank.len != 0) return SiweError.InvalidFormat;

    // Optional statement line, then a blank line
    var statement: ?[]const u8 = null;
    var next_line = lines.next() orelse return SiweError.InvalidFormat;
    if (next_line.len != 0) {
        if (std.mem.startsWith(u8, next_line, "URI: ")) return SiweError.InvalidFormat;
        statement = next_line;
        const blank2 = lines.next() orelse return SiweError.InvalidFormat;
        if (blank2.len != 0) return SiweError.InvalidFormat;
    }
    next_line = lines.next() orelse return SiweError.InvalidFormat;

    // Parse required fields
    if (!std.mem.startsWith(u8, next_line, "URI: ")) return SiweError.InvalidFormat;
    const uri = next_line[5..];

    const version_line = lines.next() orelse return SiweError.InvalidFormat;
    if (!std.mem.startsWith(u8, version_line, "Version: ")) return SiweError.InvalidFormat;
    const version = version_line[9..];

    const chain_line = lines.next() orelse return SiweError.InvalidFormat;
    if (!std.mem.startsWith(u8, chain_line, "Chain ID: ")) return SiweError.InvalidFormat;
    const chain_id = try std.fmt.parseInt(u64, chain_line[10..], 10);

    const nonce_line = lines.next() orelse return SiweError.InvalidFormat;
    if (!std.mem.startsWith(u8, nonce_line, "Nonce: ")) return SiweError.InvalidFormat;
    const nonce = nonce_line[7..];

    const issued_line = lines.next() orelse return SiweError.InvalidFormat;
    if (!std.mem.startsWith(u8, issued_line, "Issued At: ")) return SiweError.InvalidFormat;
    const issued_at = issued_line[11..];

    var borrowed = SiweMessage{
        .domain = domain,
        .address = addr,
        .statement = statement,
        .uri = uri,
        .version = version,
        .chain_id = chain_id,
        .nonce = nonce,
        .issued_at = issued_at,
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };
    try parseOptionalFields(allocator, &lines, &borrowed);
    defer if (borrowed.resources) |r| allocator.free(r);
    return dupeParsed(allocator, &borrowed);
}

fn parseOptionalFields(
    allocator: Allocator,
    lines: *std.mem.SplitIterator(u8, .scalar),
    msg: *SiweMessage,
) !void {
    var resources = std.ArrayList([]const u8).empty;
    errdefer resources.deinit(allocator);
    var in_resources = false;

    while (lines.next()) |line| {
        if (in_resources) {
            if (!std.mem.startsWith(u8, line, "- ")) return SiweError.InvalidFormat;
            try resources.append(allocator, line[2..]);
        } else if (std.mem.startsWith(u8, line, "Expiration Time: ")) {
            if (msg.expiration_time != null) return SiweError.InvalidFormat;
            msg.expiration_time = line["Expiration Time: ".len..];
        } else if (std.mem.startsWith(u8, line, "Not Before: ")) {
            if (msg.not_before != null) return SiweError.InvalidFormat;
            msg.not_before = line["Not Before: ".len..];
        } else if (std.mem.startsWith(u8, line, "Request ID: ")) {
            if (msg.request_id != null) return SiweError.InvalidFormat;
            msg.request_id = line["Request ID: ".len..];
        } else if (std.mem.eql(u8, line, "Resources:")) {
            in_resources = true;
        } else {
            return SiweError.InvalidFormat;
        }
    }

    if (in_resources) {
        if (resources.items.len == 0) return SiweError.InvalidFormat;
        msg.resources = try resources.toOwnedSlice(allocator);
    }
}

fn dupeResources(allocator: Allocator, list: ?[]const []const u8) Allocator.Error!?[]const []const u8 {
    const src = list orelse return null;
    const out = try allocator.alloc([]const u8, src.len);
    var filled: usize = 0;
    errdefer {
        for (out[0..filled]) |item| allocator.free(item);
        allocator.free(out);
    }
    for (src) |item| {
        out[filled] = try allocator.dupe(u8, item);
        filled += 1;
    }
    return out;
}

/// Copy the text fields parseSiweMessage reads into allocator-owned memory.
/// On OutOfMemory every copy made so far is freed.
fn dupeParsed(allocator: Allocator, m: *const SiweMessage) Allocator.Error!SiweMessage {
    const domain = try allocator.dupe(u8, m.domain);
    errdefer allocator.free(domain);
    const statement = if (m.statement) |s| try allocator.dupe(u8, s) else null;
    errdefer if (statement) |s| allocator.free(s);
    const uri = try allocator.dupe(u8, m.uri);
    errdefer allocator.free(uri);
    const version = try allocator.dupe(u8, m.version);
    errdefer allocator.free(version);
    const nonce = try allocator.dupe(u8, m.nonce);
    errdefer allocator.free(nonce);
    const issued_at = try allocator.dupe(u8, m.issued_at);
    errdefer allocator.free(issued_at);
    const expiration_time = if (m.expiration_time) |s| try allocator.dupe(u8, s) else null;
    errdefer if (expiration_time) |s| allocator.free(s);
    const not_before = if (m.not_before) |s| try allocator.dupe(u8, s) else null;
    errdefer if (not_before) |s| allocator.free(s);
    const request_id = if (m.request_id) |s| try allocator.dupe(u8, s) else null;
    errdefer if (request_id) |s| allocator.free(s);
    const resources = try dupeResources(allocator, m.resources);

    return .{
        .domain = domain,
        .address = m.address,
        .statement = statement,
        .uri = uri,
        .version = version,
        .chain_id = m.chain_id,
        .nonce = nonce,
        .issued_at = issued_at,
        .expiration_time = expiration_time,
        .not_before = not_before,
        .request_id = request_id,
        .resources = resources,
    };
}

// Tests

test "SIWE message formatting" {
    const allocator = testing.allocator;

    const message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = "Sign in to Example",
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    // Check key components
    try testing.expect(std.mem.indexOf(u8, formatted, "example.com wants you") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Sign in to Example") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Chain ID: 1") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Nonce: 32891756") != null);
}

test "SIWE message with all fields" {
    const allocator = testing.allocator;

    const resources = [_][]const u8{
        "https://example.com/my-account",
        "https://example.com/settings",
    };

    const message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = "Sign in to Example",
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = "2021-10-01T16:25:24Z",
        .not_before = "2021-09-30T16:00:00Z",
        .request_id = "some-request-id",
        .resources = &resources,
    };

    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    // Check optional fields
    try testing.expect(std.mem.indexOf(u8, formatted, "Expiration Time: 2021-10-01T16:25:24Z") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Not Before: 2021-09-30T16:00:00Z") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Request ID: some-request-id") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Resources:") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "- https://example.com/my-account") != null);
}

test "SIWE message validation" {
    var message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    // Valid message
    try message.validate();

    // Empty domain
    message.domain = "";
    try testing.expectError(SiweError.EmptyDomain, message.validate());
    message.domain = "example.com";

    // Empty URI
    message.uri = "";
    try testing.expectError(SiweError.EmptyUri, message.validate());
    message.uri = "https://example.com";

    // Invalid version
    message.version = "2";
    try testing.expectError(SiweError.InvalidVersion, message.validate());
    message.version = "1";

    // Empty nonce
    message.nonce = "";
    try testing.expectError(SiweError.EmptyNonce, message.validate());
    message.nonce = "32891756";

    // Invalid timestamp
    message.issued_at = "not-a-timestamp";
    try testing.expectError(SiweError.InvalidIssuedAt, message.validate());
}

test "SIWE message signature verification" {
    const allocator = testing.allocator;
    const Crypto = crypto_pkg.Crypto;

    // Deterministic test key; derive its address
    const private_key = [_]u8{0x4c} ++ @as([30]u8, @splat(0x08)) ++ [_]u8{0x1f};
    const public_key = try Crypto.unaudited_getPublicKey(private_key);
    const signer = Address.fromPublicKey(public_key.x, public_key.y);

    var message = SiweMessage{
        .domain = "example.com",
        .address = signer,
        .statement = "Sign in to Example",
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    // Sign the EIP-191 hash of the formatted message
    const formatted = try message.format(allocator);
    defer allocator.free(formatted);
    const message_hash = try hash_mod.eip191HashMessage(formatted, allocator);
    const sig = try Crypto.unaudited_signHash(message_hash, private_key);

    var r: [32]u8 = undefined;
    var s: [32]u8 = undefined;
    std.mem.writeInt(u256, &r, sig.r, .big);
    std.mem.writeInt(u256, &s, sig.s, .big);
    const signature = Signature{ .r = r, .s = s, .v = sig.v };

    try testing.expect(try verifySiweMessage(allocator, &message, signature));

    // Tampered message no longer verifies against the signer
    message.nonce = "99999999";
    try testing.expect(!try verifySiweMessage(allocator, &message, signature));
}

test "SIWE message parsing" {
    const allocator = testing.allocator;

    const text =
        \\example.com wants you to sign in with your Ethereum account:
        \\0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2
        \\
        \\Sign in to Example
        \\
        \\URI: https://example.com
        \\Version: 1
        \\Chain ID: 1
        \\Nonce: 32891756
        \\Issued At: 2021-09-30T16:25:24Z
    ;

    const parsed = try parseSiweMessage(allocator, text);
    defer {
        allocator.free(parsed.domain);
        if (parsed.statement) |s| allocator.free(s);
        allocator.free(parsed.uri);
        allocator.free(parsed.version);
        allocator.free(parsed.nonce);
        allocator.free(parsed.issued_at);
    }

    try testing.expectEqualStrings("example.com", parsed.domain);
    try testing.expectEqualStrings("Sign in to Example", parsed.statement.?);
    try testing.expectEqualStrings("https://example.com", parsed.uri);
    try testing.expectEqual(@as(u64, 1), parsed.chain_id);
}

test "format() with no optional fields" {
    const allocator = testing.allocator;

    const message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    try testing.expect(std.mem.indexOf(u8, formatted, "example.com wants you") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "URI: https://example.com") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Version: 1") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Chain ID: 1") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Nonce: 32891756") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Issued At: 2021-09-30T16:25:24Z") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Expiration Time:") == null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Not Before:") == null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Request ID:") == null);
    try testing.expect(std.mem.indexOf(u8, formatted, "Resources:") == null);
}

test "format() with statement only" {
    const allocator = testing.allocator;

    const message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = "This is a test statement",
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    try testing.expect(std.mem.indexOf(u8, formatted, "This is a test statement") != null);
}

test "format() with expiration_time only" {
    const allocator = testing.allocator;

    const message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = "2021-10-01T16:25:24Z",
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    try testing.expect(std.mem.indexOf(u8, formatted, "Expiration Time: 2021-10-01T16:25:24Z") != null);
}

test "format() with not_before only" {
    const allocator = testing.allocator;

    const message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = "2021-09-30T16:00:00Z",
        .request_id = null,
        .resources = null,
    };

    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    try testing.expect(std.mem.indexOf(u8, formatted, "Not Before: 2021-09-30T16:00:00Z") != null);
}

test "format() with request_id only" {
    const allocator = testing.allocator;

    const message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = "test-request-id-123",
        .resources = null,
    };

    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    try testing.expect(std.mem.indexOf(u8, formatted, "Request ID: test-request-id-123") != null);
}

test "format() with single resource" {
    const allocator = testing.allocator;

    const resources = [_][]const u8{
        "https://example.com/resource1",
    };

    const message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = &resources,
    };

    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    try testing.expect(std.mem.indexOf(u8, formatted, "Resources:") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "- https://example.com/resource1") != null);
}

test "format() with multiple resources" {
    const allocator = testing.allocator;

    const resources = [_][]const u8{
        "https://example.com/resource1",
        "https://example.com/resource2",
        "https://example.com/resource3",
    };

    const message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = &resources,
    };

    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    try testing.expect(std.mem.indexOf(u8, formatted, "Resources:") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "- https://example.com/resource1") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "- https://example.com/resource2") != null);
    try testing.expect(std.mem.indexOf(u8, formatted, "- https://example.com/resource3") != null);
}

test "validate() with invalid expiration_time timestamp" {
    var message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = "invalid-timestamp",
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    try testing.expectError(SiweError.InvalidExpirationTime, message.validate());
}

test "validate() with invalid not_before timestamp" {
    var message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = "2021-09-30",
        .request_id = null,
        .resources = null,
    };

    try testing.expectError(SiweError.InvalidNotBefore, message.validate());
}

test "validate() with valid optional timestamps" {
    var message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = "2021-10-01T16:25:24Z",
        .not_before = "2021-09-30T16:00:00Z",
        .request_id = null,
        .resources = null,
    };

    try message.validate();
}

test "isValidTimestamp() with various invalid formats" {
    try testing.expect(!isValidTimestamp(""));
    try testing.expect(!isValidTimestamp("2021-09-30"));
    try testing.expect(!isValidTimestamp("2021/09/30T16:25:24Z"));
    try testing.expect(!isValidTimestamp("2021-09-30 16:25:24"));
    try testing.expect(!isValidTimestamp("2021-09-30T16:25:24"));
    try testing.expect(!isValidTimestamp("2021-09-30T16-25-24Z"));
    try testing.expect(!isValidTimestamp("21-09-30T16:25:24Z"));
}

test "isValidTimestamp() with valid formats" {
    try testing.expect(isValidTimestamp("2021-09-30T16:25:24Z"));
    try testing.expect(isValidTimestamp("2024-12-31T23:59:59Z"));
    try testing.expect(isValidTimestamp("2000-01-01T00:00:00Z"));
}

test "validate() domain edge cases" {
    var message = SiweMessage{
        .domain = "a",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    try message.validate();

    message.domain = "verylongdomainnamewithmanycharactersexample.com";
    try message.validate();
}

test "validate() uri edge cases" {
    var message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "h",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    try message.validate();

    message.uri = "https://example.com/very/long/path/with/many/segments?query=params&more=data";
    try message.validate();
}

test "validate() nonce edge cases" {
    var message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "1",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    try message.validate();

    message.nonce = "verylongnoncewithmanycharacters1234567890";
    try message.validate();
}

test "validate() version must be exactly 1" {
    var message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    try message.validate();

    message.version = "0";
    try testing.expectError(SiweError.InvalidVersion, message.validate());

    message.version = "2";
    try testing.expectError(SiweError.InvalidVersion, message.validate());

    message.version = "1.0";
    try testing.expectError(SiweError.InvalidVersion, message.validate());
}

test "message roundtrip: format then parse" {
    const allocator = testing.allocator;

    const message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = "Sign in to Example",
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    const parsed = try parseSiweMessage(allocator, formatted);
    defer {
        allocator.free(parsed.domain);
        if (parsed.statement) |s| allocator.free(s);
        allocator.free(parsed.uri);
        allocator.free(parsed.version);
        allocator.free(parsed.nonce);
        allocator.free(parsed.issued_at);
    }

    try testing.expectEqualStrings(message.domain, parsed.domain);
    try testing.expect(message.address.eql(parsed.address));
    try testing.expectEqualStrings(message.statement.?, parsed.statement.?);
    try testing.expectEqualStrings(message.uri, parsed.uri);
    try testing.expectEqualStrings(message.version, parsed.version);
    try testing.expectEqual(message.chain_id, parsed.chain_id);
    try testing.expectEqualStrings(message.nonce, parsed.nonce);
    try testing.expectEqualStrings(message.issued_at, parsed.issued_at);
}

test "message roundtrip: format then parse without statement" {
    const allocator = testing.allocator;

    const message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    const parsed = try parseSiweMessage(allocator, formatted);
    defer {
        allocator.free(parsed.domain);
        if (parsed.statement) |s| allocator.free(s);
        allocator.free(parsed.uri);
        allocator.free(parsed.version);
        allocator.free(parsed.nonce);
        allocator.free(parsed.issued_at);
    }

    try testing.expectEqualStrings(message.domain, parsed.domain);
    try testing.expect(message.address.eql(parsed.address));
    try testing.expect(parsed.statement == null);
    try testing.expectEqualStrings(message.uri, parsed.uri);
    try testing.expectEqualStrings(message.version, parsed.version);
    try testing.expectEqual(message.chain_id, parsed.chain_id);
    try testing.expectEqualStrings(message.nonce, parsed.nonce);
    try testing.expectEqualStrings(message.issued_at, parsed.issued_at);
}

test "format() field ordering requirements" {
    const allocator = testing.allocator;

    const resources = [_][]const u8{
        "https://example.com/resource1",
    };

    const message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = "Test statement",
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = "2021-10-01T16:25:24Z",
        .not_before = "2021-09-30T16:00:00Z",
        .request_id = "test-id",
        .resources = &resources,
    };

    const formatted = try message.format(allocator);
    defer allocator.free(formatted);

    const domain_pos = std.mem.indexOf(u8, formatted, "example.com wants you").?;
    const address_pos = std.mem.indexOf(u8, formatted, "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2").?;
    const statement_pos = std.mem.indexOf(u8, formatted, "Test statement").?;
    const uri_pos = std.mem.indexOf(u8, formatted, "URI: https://example.com").?;
    const version_pos = std.mem.indexOf(u8, formatted, "Version: 1").?;
    const chain_pos = std.mem.indexOf(u8, formatted, "Chain ID: 1").?;
    const nonce_pos = std.mem.indexOf(u8, formatted, "Nonce: 32891756").?;
    const issued_pos = std.mem.indexOf(u8, formatted, "Issued At: 2021-09-30T16:25:24Z").?;
    const expiration_pos = std.mem.indexOf(u8, formatted, "Expiration Time: 2021-10-01T16:25:24Z").?;
    const not_before_pos = std.mem.indexOf(u8, formatted, "Not Before: 2021-09-30T16:00:00Z").?;
    const request_pos = std.mem.indexOf(u8, formatted, "Request ID: test-id").?;
    const resources_pos = std.mem.indexOf(u8, formatted, "Resources:").?;

    try testing.expect(domain_pos < address_pos);
    try testing.expect(address_pos < statement_pos);
    try testing.expect(statement_pos < uri_pos);
    try testing.expect(uri_pos < version_pos);
    try testing.expect(version_pos < chain_pos);
    try testing.expect(chain_pos < nonce_pos);
    try testing.expect(nonce_pos < issued_pos);
    try testing.expect(issued_pos < expiration_pos);
    try testing.expect(expiration_pos < not_before_pos);
    try testing.expect(not_before_pos < request_pos);
    try testing.expect(request_pos < resources_pos);
}

test "format() with different chain IDs" {
    const allocator = testing.allocator;

    var message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = null,
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    message.chain_id = 1;
    const formatted1 = try message.format(allocator);
    defer allocator.free(formatted1);
    try testing.expect(std.mem.indexOf(u8, formatted1, "Chain ID: 1\n") != null);

    message.chain_id = 137;
    const formatted137 = try message.format(allocator);
    defer allocator.free(formatted137);
    try testing.expect(std.mem.indexOf(u8, formatted137, "Chain ID: 137") != null);

    message.chain_id = 42161;
    const formatted42161 = try message.format(allocator);
    defer allocator.free(formatted42161);
    try testing.expect(std.mem.indexOf(u8, formatted42161, "Chain ID: 42161") != null);
}

test "validate() accepts all valid optional field combinations" {
    const allocator = testing.allocator;

    const resources = [_][]const u8{"https://example.com/resource1"};

    var message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = "Test",
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = "2021-10-01T16:25:24Z",
        .not_before = "2021-09-30T16:00:00Z",
        .request_id = "test-id",
        .resources = &resources,
    };

    try message.validate();

    message.statement = null;
    try message.validate();

    message.expiration_time = null;
    try message.validate();

    message.not_before = null;
    try message.validate();

    message.request_id = null;
    try message.validate();

    message.resources = null;
    try message.validate();

    _ = allocator;
}

test "format() matches EIP-4361 layout exactly" {
    const allocator = testing.allocator;

    var message = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2"),
        .statement = "Sign in to Example",
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = null,
        .not_before = null,
        .request_id = null,
        .resources = null,
    };

    const with_statement = try message.format(allocator);
    defer allocator.free(with_statement);
    try testing.expectEqualStrings(
        "example.com wants you to sign in with your Ethereum account:\n" ++
            "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2\n\n" ++
            "Sign in to Example\n\n" ++
            "URI: https://example.com\nVersion: 1\nChain ID: 1\nNonce: 32891756\nIssued At: 2021-09-30T16:25:24Z",
        with_statement,
    );

    message.statement = null;
    const without_statement = try message.format(allocator);
    defer allocator.free(without_statement);
    try testing.expectEqualStrings(
        "example.com wants you to sign in with your Ethereum account:\n" ++
            "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2\n\n\n" ++
            "URI: https://example.com\nVersion: 1\nChain ID: 1\nNonce: 32891756\nIssued At: 2021-09-30T16:25:24Z",
        without_statement,
    );
}

fn parseAndFree(allocator: Allocator, text: []const u8) !void {
    const parsed = try parseSiweMessage(allocator, text);
    defer parsed.deinit(allocator);
    try testing.expectEqualStrings("Sign in to Example", parsed.statement.?);
    try testing.expectEqualStrings("2021-09-30T16:25:24Z", parsed.issued_at);
}

test "parseSiweMessage frees earlier copies when a later copy fails" {
    // Regression: the six dupes ran with no errdefer, so an OOM on any copy
    // after the first leaked the copies already made.
    const text =
        \\example.com wants you to sign in with your Ethereum account:
        \\0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2
        \\
        \\Sign in to Example
        \\
        \\URI: https://example.com
        \\Version: 1
        \\Chain ID: 1
        \\Nonce: 32891756
        \\Issued At: 2021-09-30T16:25:24Z
    ;
    try std.testing.checkAllAllocationFailures(testing.allocator, parseAndFree, .{text});
}

fn parseOptionalAndFree(allocator: Allocator, text: []const u8) !void {
    const parsed = try parseSiweMessage(allocator, text);
    defer parsed.deinit(allocator);
    try testing.expectEqualStrings("2021-10-01T16:25:24Z", parsed.expiration_time.?);
    try testing.expectEqualStrings("2021-09-30T16:00:00Z", parsed.not_before.?);
    try testing.expectEqualStrings("req-123", parsed.request_id.?);
    try testing.expectEqual(@as(usize, 2), parsed.resources.?.len);
    try testing.expectEqualStrings("https://example.com/a", parsed.resources.?[0]);
    try testing.expectEqualStrings("https://example.com/b", parsed.resources.?[1]);
}

test "parseSiweMessage roundtrips all optional fields and survives OOM" {
    const allocator = testing.allocator;
    const resources = [_][]const u8{
        "https://example.com/a",
        "https://example.com/b",
    };
    const msg = SiweMessage{
        .domain = "example.com",
        .address = try address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
        .statement = "Sign in to Example",
        .uri = "https://example.com",
        .version = "1",
        .chain_id = 1,
        .nonce = "32891756",
        .issued_at = "2021-09-30T16:25:24Z",
        .expiration_time = "2021-10-01T16:25:24Z",
        .not_before = "2021-09-30T16:00:00Z",
        .request_id = "req-123",
        .resources = &resources,
    };
    const formatted = try msg.format(allocator);
    defer allocator.free(formatted);

    try std.testing.checkAllAllocationFailures(allocator, parseOptionalAndFree, .{formatted});

    const bad = try std.fmt.allocPrint(allocator, "{s}\nUnexpected: line", .{formatted});
    defer allocator.free(bad);
    try testing.expectError(SiweError.InvalidFormat, parseSiweMessage(allocator, bad));
}
