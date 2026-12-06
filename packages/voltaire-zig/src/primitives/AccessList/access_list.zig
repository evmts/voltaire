const std = @import("std");
const testing = std.testing;
const address = @import("../Address/address.zig");
const crypto_pkg = @import("crypto");
const hash = crypto_pkg.Hash;
const rlp = @import("../Rlp/Rlp.zig");
const gas_constants = @import("../GasConstants/gas_constants.zig");
const Address = address.Address;
const Hash = hash.Hash;
const Allocator = std.mem.Allocator;

// EIP-2930 Access List
pub const AccessListEntry = struct {
    address: Address,
    storage_keys: []const Hash,
};

pub const AccessList = []const AccessListEntry;

// Access list gas costs
pub const ACCESS_LIST_ADDRESS_COST = 2400;
pub const ACCESS_LIST_STORAGE_KEY_COST = 1900;
pub const COLD_ACCOUNT_ACCESS_COST = 2600;
pub const COLD_STORAGE_ACCESS_COST = 2100;
pub const WARM_STORAGE_ACCESS_COST = 100;

// Access list error types
pub const AccessListError = error{
    OutOfMemory,
};

// Calculate total gas cost for access list
pub fn calculateAccessListGasCost(accessList: AccessList) u64 {
    var totalCost: u64 = 0;

    for (accessList) |entry| {
        // Cost per address
        totalCost += ACCESS_LIST_ADDRESS_COST;

        // Cost per storage key
        totalCost += ACCESS_LIST_STORAGE_KEY_COST * entry.storage_keys.len;
    }

    return totalCost;
}

// Check if address is in access list
pub fn isAddressInAccessList(accessList: AccessList, addr: Address) bool {
    for (accessList) |entry| {
        if (entry.address.eql(addr)) {
            return true;
        }
    }
    return false;
}

// Check if storage key is in access list
pub fn isStorageKeyInAccessList(
    accessList: AccessList,
    addr: Address,
    storage_key: Hash,
) bool {
    for (accessList) |entry| {
        if (entry.address.eql(addr)) {
            for (entry.storage_keys) |key| {
                if (std.mem.eql(u8, &key, &storage_key)) {
                    return true;
                }
            }
        }
    }
    return false;
}

// Wrap an already-RLP-encoded payload in a list header
fn wrapRlpList(allocator: Allocator, payload: []const u8) ![]u8 {
    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);
    if (payload.len < 56) {
        try out.append(allocator, 0xc0 + @as(u8, @intCast(payload.len)));
    } else {
        const len_bytes = try rlp.encodeLength(allocator, payload.len);
        defer allocator.free(len_bytes);
        try out.append(allocator, 0xf7 + @as(u8, @intCast(len_bytes.len)));
        try out.appendSlice(allocator, len_bytes);
    }
    try out.appendSlice(allocator, payload);
    return out.toOwnedSlice(allocator);
}

// RLP encode access list: [[address, [storageKey, ...]], ...]
pub fn encodeAccessList(allocator: Allocator, accessList: AccessList) ![]u8 {
    var body = std.ArrayList(u8).empty;
    defer body.deinit(allocator);

    for (accessList) |entry| {
        const encodedAddress = try rlp.encodeBytes(allocator, &entry.address.bytes);
        defer allocator.free(encodedAddress);

        var keysBody = std.ArrayList(u8).empty;
        defer keysBody.deinit(allocator);
        for (entry.storage_keys) |key| {
            const encodedKey = try rlp.encodeBytes(allocator, &key);
            defer allocator.free(encodedKey);
            try keysBody.appendSlice(allocator, encodedKey);
        }
        const keysListEncoded = try wrapRlpList(allocator, keysBody.items);
        defer allocator.free(keysListEncoded);

        var entryBody = std.ArrayList(u8).empty;
        defer entryBody.deinit(allocator);
        try entryBody.appendSlice(allocator, encodedAddress);
        try entryBody.appendSlice(allocator, keysListEncoded);

        const entryEncoded = try wrapRlpList(allocator, entryBody.items);
        defer allocator.free(entryEncoded);
        try body.appendSlice(allocator, entryEncoded);
    }

    return wrapRlpList(allocator, body.items);
}

// RLP decode access list
pub fn decodeAccessList(allocator: Allocator, bytes: []const u8) ![]AccessListEntry {
    const decoded = try rlp.decode(allocator, bytes, false);
    defer decoded.data.deinit(allocator);

    // Access list must be a list
    const list = switch (decoded.data) {
        .List => |l| l,
        .String => return error.InvalidAccessListFormat,
    };

    var result = std.array_list.AlignedManaged(AccessListEntry, null).init(allocator);
    defer result.deinit();
    errdefer for (result.items) |entry| allocator.free(entry.storage_keys);

    for (list) |item| {
        // Each item must be [address, [storageKeys...]]
        const itemList = switch (item) {
            .List => |l| l,
            .String => return error.InvalidAccessListItemFormat,
        };

        if (itemList.len != 2) {
            return error.InvalidAccessListItemFormat;
        }

        // Extract address
        const addressBytes = switch (itemList[0]) {
            .String => |s| s,
            .List => return error.InvalidAccessListAddressFormat,
        };

        if (addressBytes.len != 20) {
            return error.InvalidAccessListAddressLength;
        }

        var addr: Address = undefined;
        @memcpy(&addr.bytes, addressBytes);

        // Extract storage keys
        const keysList = switch (itemList[1]) {
            .List => |l| l,
            .String => return error.InvalidAccessListKeysFormat,
        };

        var keys = try allocator.alloc(Hash, keysList.len);
        errdefer allocator.free(keys);
        for (keysList, 0..) |keyData, i| {
            const keyBytes = switch (keyData) {
                .String => |s| s,
                .List => return error.InvalidAccessListKeyFormat,
            };

            if (keyBytes.len != 32) {
                return error.InvalidAccessListKeyLength;
            }

            @memcpy(&keys[i], keyBytes);
        }

        try result.append(.{
            .address = addr,
            .storage_keys = keys,
        });
    }

    return result.toOwnedSlice();
}

// Calculate gas savings from access list
pub fn calculateGasSavings(accessList: AccessList) u64 {
    var savings: u64 = 0;

    for (accessList) |entry| {
        // Save on cold account access
        savings += COLD_ACCOUNT_ACCESS_COST - ACCESS_LIST_ADDRESS_COST;

        // Save on cold storage access
        for (entry.storage_keys) |_| {
            savings += COLD_STORAGE_ACCESS_COST - ACCESS_LIST_STORAGE_KEY_COST;
        }
    }

    return savings;
}

// Deduplicate access list entries
pub fn deduplicateAccessList(
    allocator: Allocator,
    accessList: AccessList,
) ![]AccessListEntry {
    var result = std.array_list.AlignedManaged(AccessListEntry, null).init(allocator);
    defer result.deinit();
    errdefer for (result.items) |entry| allocator.free(entry.storage_keys);

    for (accessList) |entry| {
        // Check if address already exists
        var found = false;
        for (result.items) |*existing| {
            if (existing.address.eql(entry.address)) {
                // Merge storage keys
                var keys = std.array_list.AlignedManaged(Hash, null).init(allocator);
                defer keys.deinit();

                // Add existing keys
                try keys.appendSlice(existing.storage_keys);

                // Add new keys if not duplicate
                for (entry.storage_keys) |newKey| {
                    var isDuplicate = false;
                    for (existing.storage_keys) |existingKey| {
                        if (std.mem.eql(u8, &newKey, &existingKey)) {
                            isDuplicate = true;
                            break;
                        }
                    }
                    if (!isDuplicate) {
                        try keys.append(newKey);
                    }
                }

                const merged = try keys.toOwnedSlice();
                allocator.free(existing.storage_keys);
                existing.storage_keys = merged;
                found = true;
                break;
            }
        }

        if (!found) {
            const keysCopy = try allocator.dupe(Hash, entry.storage_keys);
            errdefer allocator.free(keysCopy);
            try result.append(.{
                .address = entry.address,
                .storage_keys = keysCopy,
            });
        }
    }

    return result.toOwnedSlice();
}

// Count total number of addresses in access list
pub fn addressCount(accessList: AccessList) usize {
    return accessList.len;
}

// Count total number of storage keys across all entries
pub fn storageKeyCount(accessList: AccessList) usize {
    var count: usize = 0;
    for (accessList) |entry| {
        count += entry.storage_keys.len;
    }
    return count;
}

// Check if access list is empty
pub fn isEmpty(accessList: AccessList) bool {
    return accessList.len == 0;
}

// Check if access list has net gas savings
pub fn hasSavings(accessList: AccessList) bool {
    return calculateGasSavings(accessList) > 0;
}

// Get storage keys for a specific address (returns null if address not found)
pub fn keysFor(accessList: AccessList, addr: Address) ?[]const Hash {
    for (accessList) |entry| {
        if (entry.address.eql(addr)) {
            return entry.storage_keys;
        }
    }
    return null;
}

// Merge multiple access lists and deduplicate
pub fn mergeAccessLists(
    allocator: Allocator,
    lists: []const AccessList,
) ![]AccessListEntry {
    if (lists.len == 0) {
        return &.{};
    }

    // Concatenate all lists
    var totalLen: usize = 0;
    for (lists) |list| {
        totalLen += list.len;
    }

    var combined = try allocator.alloc(AccessListEntry, totalLen);
    defer allocator.free(combined);

    var idx: usize = 0;
    for (lists) |list| {
        for (list) |entry| {
            combined[idx] = entry;
            idx += 1;
        }
    }

    // Deduplicate the combined list
    return deduplicateAccessList(allocator, combined);
}

// Add address to access list if not already present (immutable)
pub fn withAddress(
    allocator: Allocator,
    accessList: AccessList,
    addr: Address,
) ![]AccessListEntry {
    // Check if address already exists
    if (isAddressInAccessList(accessList, addr)) {
        // Return copy of original
        return try allocator.dupe(AccessListEntry, accessList);
    }

    // Create new list with additional address
    var result = try allocator.alloc(AccessListEntry, accessList.len + 1);
    @memcpy(result[0..accessList.len], accessList);
    result[accessList.len] = .{
        .address = addr,
        .storage_keys = &.{},
    };

    return result;
}

// Add storage key to access list (immutable)
// Caller owns the returned slice and every entry's storage_keys slice.
pub fn withStorageKey(
    allocator: Allocator,
    accessList: AccessList,
    addr: Address,
    storage_key: Hash,
) ![]AccessListEntry {
    var result = std.array_list.AlignedManaged(AccessListEntry, null).init(allocator);
    defer result.deinit();
    errdefer for (result.items) |entry| allocator.free(entry.storage_keys);

    var found = false;
    for (accessList) |entry| {
        var addKey = false;
        if (entry.address.eql(addr)) {
            found = true;
            addKey = true;
            for (entry.storage_keys) |key| {
                if (std.mem.eql(u8, &key, &storage_key)) {
                    addKey = false;
                    break;
                }
            }
        }

        const n = entry.storage_keys.len + @intFromBool(addKey);
        const keys = try allocator.alloc(Hash, n);
        errdefer allocator.free(keys);
        @memcpy(keys[0..entry.storage_keys.len], entry.storage_keys);
        if (addKey) keys[entry.storage_keys.len] = storage_key;
        try result.append(.{
            .address = entry.address,
            .storage_keys = keys,
        });
    }

    // If address not found, add it with the storage key
    if (!found) {
        const keys = try allocator.alloc(Hash, 1);
        errdefer allocator.free(keys);
        keys[0] = storage_key;
        try result.append(.{
            .address = addr,
            .storage_keys = keys,
        });
    }

    return result.toOwnedSlice();
}

// Tests

test "access list gas calculation" {
    _ = testing.allocator;

    const storage_keys = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002"),
    };

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &storage_keys,
        },
        .{
            .address = try Address.fromHex("0x2222222222222222222222222222222222222222"),
            .storage_keys = &.{},
        },
    };

    const gasCost = calculateAccessListGasCost(&accessList);

    // Expected: 2 addresses * 2400 + 2 storage keys * 1900 = 8600
    try testing.expectEqual(@as(u64, 8600), gasCost);
}

test "access list membership checks" {
    const storage_keys = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002"),
    };

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &storage_keys,
        },
    };

    // Test address membership
    const addr1 = try Address.fromHex("0x1111111111111111111111111111111111111111");
    const addr2 = try Address.fromHex("0x2222222222222222222222222222222222222222");

    try testing.expect(isAddressInAccessList(&accessList, addr1));
    try testing.expect(!isAddressInAccessList(&accessList, addr2));

    // Test storage key membership
    const key1 = try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001");
    const key3 = try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000003");

    try testing.expect(isStorageKeyInAccessList(&accessList, addr1, key1));
    try testing.expect(!isStorageKeyInAccessList(&accessList, addr1, key3));
    try testing.expect(!isStorageKeyInAccessList(&accessList, addr2, key1));
}

test "empty access list" {
    const accessList: AccessList = &.{};

    const gasCost = calculateAccessListGasCost(accessList);
    try testing.expectEqual(@as(u64, 0), gasCost);

    const addr = try Address.fromHex("0x1111111111111111111111111111111111111111");
    try testing.expect(!isAddressInAccessList(accessList, addr));
}

test "access list RLP encoding" {
    const allocator = testing.allocator;

    const storage_keys = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
    };

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &storage_keys,
        },
    };

    const encoded = try encodeAccessList(allocator, &accessList);
    defer allocator.free(encoded);

    // Should produce valid RLP
    try testing.expect(encoded.len > 0);
    try testing.expect(encoded[0] >= 0xc0); // RLP list prefix
}

test "access list RLP roundtrip" {
    const allocator = testing.allocator;

    const storage_keys = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002"),
    };

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &storage_keys,
        },
        .{
            .address = try Address.fromHex("0x2222222222222222222222222222222222222222"),
            .storage_keys = &.{},
        },
    };

    // Encode
    const encoded = try encodeAccessList(allocator, &accessList);
    defer allocator.free(encoded);

    // Decode
    const decoded = try decodeAccessList(allocator, encoded);
    defer {
        for (decoded) |entry| {
            allocator.free(entry.storage_keys);
        }
        allocator.free(decoded);
    }

    // Verify
    try testing.expectEqual(@as(usize, 2), decoded.len);
    try testing.expect(decoded[0].address.eql(accessList[0].address));
    try testing.expectEqual(@as(usize, 2), decoded[0].storage_keys.len);
    try testing.expect(std.mem.eql(u8, &decoded[0].storage_keys[0], &storage_keys[0]));
    try testing.expect(std.mem.eql(u8, &decoded[0].storage_keys[1], &storage_keys[1]));
    try testing.expect(decoded[1].address.eql(accessList[1].address));
    try testing.expectEqual(@as(usize, 0), decoded[1].storage_keys.len);
}

test "decode empty access list" {
    const allocator = testing.allocator;

    const empty: AccessList = &.{};
    const encoded = try encodeAccessList(allocator, empty);
    defer allocator.free(encoded);

    const decoded = try decodeAccessList(allocator, encoded);
    defer allocator.free(decoded);

    try testing.expectEqual(@as(usize, 0), decoded.len);
}

test "access list gas savings" {
    const storage_keys = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002"),
    };

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &storage_keys,
        },
    };

    const savings = calculateGasSavings(&accessList);

    // Expected savings:
    // Account: 2600 - 2400 = 200
    // Storage keys: 2 * (2100 - 1900) = 400
    // Total: 600
    try testing.expectEqual(@as(u64, 600), savings);
}

test "complex access list" {
    const allocator = testing.allocator;

    // Multiple addresses with varying storage keys
    const keys1 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002"),
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000003"),
    };

    const keys2 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000004"),
    };

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &keys1,
        },
        .{
            .address = try Address.fromHex("0x2222222222222222222222222222222222222222"),
            .storage_keys = &keys2,
        },
        .{
            .address = try Address.fromHex("0x3333333333333333333333333333333333333333"),
            .storage_keys = &.{}, // No storage keys
        },
    };

    const gasCost = calculateAccessListGasCost(&accessList);

    // Expected:
    // 3 addresses * 2400 = 7200
    // 4 storage keys * 1900 = 7600
    // Total: 14800
    try testing.expectEqual(@as(u64, 14800), gasCost);

    // Test encoding
    const encoded = try encodeAccessList(allocator, &accessList);
    defer allocator.free(encoded);

    try testing.expect(encoded.len > 0);
}

test "deduplicate access list" {
    const allocator = testing.allocator;

    const keys1 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002"),
    };

    const keys2 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002"), // Duplicate
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000003"),
    };

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &keys1,
        },
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"), // Same address
            .storage_keys = &keys2,
        },
    };

    const deduped = try deduplicateAccessList(allocator, &accessList);
    defer {
        for (deduped) |entry| {
            allocator.free(entry.storage_keys);
        }
        allocator.free(deduped);
    }

    // Should have one entry with three unique keys
    try testing.expectEqual(@as(usize, 1), deduped.len);
    try testing.expectEqual(@as(usize, 3), deduped[0].storage_keys.len);
}

// Additional edge case tests for access list

test "access list with single address no storage keys" {
    const allocator = testing.allocator;

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &.{},
        },
    };

    // Gas cost should only include address cost
    const gasCost = calculateAccessListGasCost(&accessList);
    try testing.expectEqual(@as(u64, ACCESS_LIST_ADDRESS_COST), gasCost);

    // Should still encode properly
    const encoded = try encodeAccessList(allocator, &accessList);
    defer allocator.free(encoded);
    try testing.expect(encoded.len > 0);
}

test "access list membership with non-existent address" {
    const storage_keys = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
    };

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &storage_keys,
        },
    };

    const non_existent = try Address.fromHex("0x9999999999999999999999999999999999999999");
    const key = try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001");

    // Address not in list
    try testing.expect(!isAddressInAccessList(&accessList, non_existent));

    // Storage key should not be found for non-existent address
    try testing.expect(!isStorageKeyInAccessList(&accessList, non_existent, key));
}

test "access list with maximum practical size" {
    const allocator = testing.allocator;

    // Create a large access list (100 addresses with 10 keys each)
    var entries = try allocator.alloc(AccessListEntry, 100);
    defer allocator.free(entries);

    var all_keys = try allocator.alloc([10]Hash, 100);
    defer allocator.free(all_keys);

    for (0..100) |i| {
        for (0..10) |j| {
            all_keys[i][j] = try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001");
        }

        var addr_bytes: [20]u8 = undefined;
        @memset(&addr_bytes, @intCast(i));

        entries[i] = .{
            .address = Address{ .bytes = addr_bytes },
            .storage_keys = &all_keys[i],
        };
    }

    const gasCost = calculateAccessListGasCost(entries);

    // Expected: 100 addresses * 2400 + 1000 keys * 1900
    try testing.expectEqual(@as(u64, 100 * ACCESS_LIST_ADDRESS_COST + 1000 * ACCESS_LIST_STORAGE_KEY_COST), gasCost);
}

test "deduplicate access list with no duplicates" {
    const allocator = testing.allocator;

    const keys1 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
    };

    const keys2 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002"),
    };

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &keys1,
        },
        .{
            .address = try Address.fromHex("0x2222222222222222222222222222222222222222"),
            .storage_keys = &keys2,
        },
    };

    const deduped = try deduplicateAccessList(allocator, &accessList);
    defer {
        for (deduped) |entry| {
            allocator.free(entry.storage_keys);
        }
        allocator.free(deduped);
    }

    // Should have two entries since addresses are different
    try testing.expectEqual(@as(usize, 2), deduped.len);
    try testing.expectEqual(@as(usize, 1), deduped[0].storage_keys.len);
    try testing.expectEqual(@as(usize, 1), deduped[1].storage_keys.len);
}

test "gas savings calculation edge cases" {
    // Empty access list
    const empty: AccessList = &.{};
    try testing.expectEqual(@as(u64, 0), calculateGasSavings(empty));

    // Single address, no keys
    const single_addr = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &.{},
        },
    };

    const savings = calculateGasSavings(&single_addr);
    // Account savings only: 2600 - 2400 = 200
    try testing.expectEqual(@as(u64, COLD_ACCOUNT_ACCESS_COST - ACCESS_LIST_ADDRESS_COST), savings);
}

test "access list RLP encoding with large storage keys" {
    const allocator = testing.allocator;

    // Create an entry with many storage keys
    var storage_keys: [50]Hash = undefined;
    for (0..50) |i| {
        var key_bytes: [32]u8 = undefined;
        @memset(&key_bytes, @intCast(i));
        storage_keys[i] = key_bytes;
    }

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &storage_keys,
        },
    };

    const encoded = try encodeAccessList(allocator, &accessList);
    defer allocator.free(encoded);

    // Should be a large encoding
    try testing.expect(encoded.len > 1600); // At least 50 * 32 bytes for keys
    try testing.expect(encoded[0] >= 0xc0); // RLP list prefix
}

test "addressCount" {
    const storage_keys = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
    };

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &storage_keys,
        },
        .{
            .address = try Address.fromHex("0x2222222222222222222222222222222222222222"),
            .storage_keys = &.{},
        },
    };

    try testing.expectEqual(@as(usize, 2), addressCount(&accessList));

    const empty: AccessList = &.{};
    try testing.expectEqual(@as(usize, 0), addressCount(empty));
}

test "storageKeyCount" {
    const keys1 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002"),
    };

    const keys2 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000003"),
    };

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &keys1,
        },
        .{
            .address = try Address.fromHex("0x2222222222222222222222222222222222222222"),
            .storage_keys = &keys2,
        },
    };

    try testing.expectEqual(@as(usize, 3), storageKeyCount(&accessList));

    const empty: AccessList = &.{};
    try testing.expectEqual(@as(usize, 0), storageKeyCount(empty));
}

test "isEmpty" {
    const empty: AccessList = &.{};
    try testing.expect(isEmpty(empty));

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &.{},
        },
    };

    try testing.expect(!isEmpty(&accessList));
}

test "hasSavings" {
    // Empty list has no savings
    const empty: AccessList = &.{};
    try testing.expect(!hasSavings(empty));

    // List with entries has savings
    const storage_keys = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
    };

    const accessList = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &storage_keys,
        },
    };

    try testing.expect(hasSavings(&accessList));
}

test "keysFor" {
    const keys1 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002"),
    };

    const addr1 = try Address.fromHex("0x1111111111111111111111111111111111111111");
    const addr2 = try Address.fromHex("0x2222222222222222222222222222222222222222");

    const accessList = [_]AccessListEntry{
        .{
            .address = addr1,
            .storage_keys = &keys1,
        },
    };

    // Found address
    const found = keysFor(&accessList, addr1);
    try testing.expect(found != null);
    try testing.expectEqual(@as(usize, 2), found.?.len);

    // Not found address
    const notFound = keysFor(&accessList, addr2);
    try testing.expect(notFound == null);
}

test "mergeAccessLists" {
    const allocator = testing.allocator;

    const keys1 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
    };

    const keys2 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002"),
    };

    const list1 = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x1111111111111111111111111111111111111111"),
            .storage_keys = &keys1,
        },
    };

    const list2 = [_]AccessListEntry{
        .{
            .address = try Address.fromHex("0x2222222222222222222222222222222222222222"),
            .storage_keys = &keys2,
        },
    };

    const lists = [_]AccessList{ &list1, &list2 };
    const merged = try mergeAccessLists(allocator, &lists);
    defer {
        for (merged) |entry| {
            allocator.free(entry.storage_keys);
        }
        allocator.free(merged);
    }

    try testing.expectEqual(@as(usize, 2), merged.len);

    // Test empty merge
    const emptyLists: []const AccessList = &.{};
    const emptyMerged = try mergeAccessLists(allocator, emptyLists);
    try testing.expectEqual(@as(usize, 0), emptyMerged.len);
}

test "mergeAccessLists with duplicates" {
    const allocator = testing.allocator;

    const keys1 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001"),
    };

    const keys2 = [_]Hash{
        try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002"),
    };

    const addr = try Address.fromHex("0x1111111111111111111111111111111111111111");

    const list1 = [_]AccessListEntry{
        .{
            .address = addr,
            .storage_keys = &keys1,
        },
    };

    const list2 = [_]AccessListEntry{
        .{
            .address = addr,
            .storage_keys = &keys2,
        },
    };

    const lists = [_]AccessList{ &list1, &list2 };
    const merged = try mergeAccessLists(allocator, &lists);
    defer {
        for (merged) |entry| {
            allocator.free(entry.storage_keys);
        }
        allocator.free(merged);
    }

    // Should merge to single entry with both keys
    try testing.expectEqual(@as(usize, 1), merged.len);
    try testing.expectEqual(@as(usize, 2), merged[0].storage_keys.len);
}

test "withAddress" {
    const allocator = testing.allocator;

    // Add to empty list
    const empty: AccessList = &.{};
    const addr1 = try Address.fromHex("0x1111111111111111111111111111111111111111");

    const result1 = try withAddress(allocator, empty, addr1);
    defer allocator.free(result1);

    try testing.expectEqual(@as(usize, 1), result1.len);
    try testing.expect(result1[0].address.eql(addr1));
    try testing.expectEqual(@as(usize, 0), result1[0].storage_keys.len);

    // Add address that already exists
    const result2 = try withAddress(allocator, result1, addr1);
    defer allocator.free(result2);

    try testing.expectEqual(@as(usize, 1), result2.len);

    // Add new address
    const addr2 = try Address.fromHex("0x2222222222222222222222222222222222222222");
    const result3 = try withAddress(allocator, result1, addr2);
    defer allocator.free(result3);

    try testing.expectEqual(@as(usize, 2), result3.len);
}

test "withStorageKey" {
    const allocator = testing.allocator;

    const addr1 = try Address.fromHex("0x1111111111111111111111111111111111111111");
    const key1 = try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000001");
    const key2 = try hash.fromHex("0x0000000000000000000000000000000000000000000000000000000000000002");

    // Add to empty list
    const empty: AccessList = &.{};
    const result1 = try withStorageKey(allocator, empty, addr1, key1);
    defer {
        for (result1) |entry| {
            allocator.free(entry.storage_keys);
        }
        allocator.free(result1);
    }

    try testing.expectEqual(@as(usize, 1), result1.len);
    try testing.expect(result1[0].address.eql(addr1));
    try testing.expectEqual(@as(usize, 1), result1[0].storage_keys.len);

    // Add another key to same address
    const result2 = try withStorageKey(allocator, result1, addr1, key2);
    defer {
        for (result2) |entry| {
            allocator.free(entry.storage_keys);
        }
        allocator.free(result2);
    }

    try testing.expectEqual(@as(usize, 1), result2.len);
    try testing.expectEqual(@as(usize, 2), result2[0].storage_keys.len);

    // Add duplicate key (should not duplicate)
    const result3 = try withStorageKey(allocator, result2, addr1, key1);
    defer {
        for (result3) |entry| {
            allocator.free(entry.storage_keys);
        }
        allocator.free(result3);
    }

    try testing.expectEqual(@as(usize, 1), result3.len);
    try testing.expectEqual(@as(usize, 2), result3[0].storage_keys.len);
}

// ============================================================================
// EIP-2929 Warm/Cold Access Tracking
// ============================================================================

pub const StorageSlotKey = struct {
    address: Address,
    slot: u256,

    pub fn hash(key: StorageSlotKey) u32 {
        var hasher = std.hash.Wyhash.init(0);
        hasher.update(&key.address.bytes);
        hasher.update(std.mem.asBytes(&key.slot));
        return @truncate(hasher.final());
    }

    pub fn eql(a: StorageSlotKey, b: StorageSlotKey) bool {
        return a.address.eql(b.address) and a.slot == b.slot;
    }
};

const StorageSlotKeyContext = struct {
    pub fn hash(self: @This(), key: StorageSlotKey) u32 {
        _ = self;
        return StorageSlotKey.hash(key);
    }

    pub fn eql(self: @This(), a: StorageSlotKey, b: StorageSlotKey, b_index: usize) bool {
        _ = self;
        _ = b_index;
        return StorageSlotKey.eql(a, b);
    }
};

const AddressContext = std.array_hash_map.AutoContext(Address);

const AddressSet = std.array_hash_map.ArrayHashMap(Address, void, AddressContext, false);
const SlotSet = std.array_hash_map.ArrayHashMap(StorageSlotKey, void, StorageSlotKeyContext, false);

pub const AccessListManager = struct {
    warm_addresses: AddressSet,
    warm_storage_slots: SlotSet,
    allocator: Allocator,

    pub fn init(allocator: Allocator) AccessListManager {
        return .{
            .warm_addresses = .empty,
            .warm_storage_slots = .empty,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *AccessListManager) void {
        self.warm_addresses.deinit(self.allocator);
        self.warm_storage_slots.deinit(self.allocator);
    }

    pub fn accessAddress(self: *AccessListManager, addr: Address) !u64 {
        const entry = try self.warm_addresses.getOrPut(self.allocator, addr);
        return if (entry.found_existing)
            gas_constants.WarmStorageReadCost
        else
            gas_constants.ColdAccountAccessCost;
    }

    pub fn accessStorageSlot(self: *AccessListManager, addr: Address, slot: u256) !u64 {
        const key = StorageSlotKey{ .address = addr, .slot = slot };
        const entry = try self.warm_storage_slots.getOrPut(self.allocator, key);
        return if (entry.found_existing)
            gas_constants.WarmStorageReadCost
        else
            gas_constants.ColdSloadCost;
    }

    pub fn preWarmAddresses(self: *AccessListManager, addresses: []const Address) !void {
        for (addresses) |addr| {
            _ = try self.warm_addresses.getOrPut(self.allocator, addr);
        }
    }

    pub fn preWarmStorageSlots(self: *AccessListManager, slots: []const StorageSlotKey) !void {
        for (slots) |slot| {
            _ = try self.warm_storage_slots.getOrPut(self.allocator, slot);
        }
    }

    pub fn preWarmFromAccessList(self: *AccessListManager, access_list: AccessList) !void {
        for (access_list) |entry| {
            _ = try self.warm_addresses.getOrPut(self.allocator, entry.address);
            for (entry.storage_keys) |key_hash| {
                const slot = std.mem.readInt(u256, &key_hash, .big);
                const key = StorageSlotKey{ .address = entry.address, .slot = slot };
                _ = try self.warm_storage_slots.getOrPut(self.allocator, key);
            }
        }
    }

    pub fn isAddressWarm(self: *const AccessListManager, addr: Address) bool {
        return self.warm_addresses.contains(addr);
    }

    pub fn isStorageSlotWarm(self: *const AccessListManager, addr: Address, slot: u256) bool {
        const key = StorageSlotKey{ .address = addr, .slot = slot };
        return self.warm_storage_slots.contains(key);
    }

    pub fn clear(self: *AccessListManager) void {
        self.warm_addresses.clearRetainingCapacity();
        self.warm_storage_slots.clearRetainingCapacity();
    }

    pub fn snapshot(self: *const AccessListManager) !AccessListSnapshot {
        var addr_snapshot = std.AutoHashMap(Address, void).init(self.allocator);
        errdefer addr_snapshot.deinit();
        var addr_it = self.warm_addresses.iterator();
        while (addr_it.next()) |entry| {
            try addr_snapshot.put(entry.key_ptr.*, {});
        }

        var slot_snapshot: SlotSet = .empty;
        errdefer slot_snapshot.deinit(self.allocator);
        var slot_it = self.warm_storage_slots.iterator();
        while (slot_it.next()) |entry| {
            try slot_snapshot.put(self.allocator, entry.key_ptr.*, {});
        }

        return .{
            .addresses = addr_snapshot,
            .slots = slot_snapshot,
            .allocator = self.allocator,
        };
    }

    pub fn restore(self: *AccessListManager, snap: AccessListSnapshot) !void {
        self.warm_addresses.clearRetainingCapacity();
        var addr_it = snap.addresses.iterator();
        while (addr_it.next()) |entry| {
            try self.warm_addresses.put(self.allocator, entry.key_ptr.*, {});
        }

        self.warm_storage_slots.clearRetainingCapacity();
        var slot_it = snap.slots.iterator();
        while (slot_it.next()) |entry| {
            try self.warm_storage_slots.put(self.allocator, entry.key_ptr.*, {});
        }
    }
};

pub const AccessListSnapshot = struct {
    addresses: std.AutoHashMap(Address, void),
    slots: SlotSet,
    allocator: Allocator,

    pub fn deinit(self: *AccessListSnapshot) void {
        self.addresses.deinit();
        self.slots.deinit(self.allocator);
    }
};

test "AccessListManager compiles on Zig 0.17.1 and tracks warm/cold access" {
    // Regression: the manager used the removed managed ArrayHashMap API
    // (`init(allocator)`, `getOrPut(key)`), so any reference failed to compile.
    var manager = AccessListManager.init(std.testing.allocator);
    defer manager.deinit();
    const a = Address{ .bytes = @splat(0x01) };
    try std.testing.expectEqual(@as(u64, gas_constants.ColdAccountAccessCost), try manager.accessAddress(a));
    try std.testing.expectEqual(@as(u64, gas_constants.WarmStorageReadCost), try manager.accessAddress(a));
    try std.testing.expectEqual(@as(u64, gas_constants.ColdSloadCost), try manager.accessStorageSlot(a, 9));
    try std.testing.expectEqual(@as(u64, gas_constants.WarmStorageReadCost), try manager.accessStorageSlot(a, 9));
    const keys = [_]Hash{@splat(0x02)};
    try manager.preWarmFromAccessList(&.{.{ .address = Address{ .bytes = @splat(0x03) }, .storage_keys = &keys }});
    var snap = try manager.snapshot();
    defer snap.deinit();
    manager.clear();
    try std.testing.expect(!manager.isAddressWarm(a));
    try manager.restore(snap);
    try std.testing.expect(manager.isAddressWarm(a));
    try std.testing.expect(manager.isStorageSlotWarm(Address{ .bytes = @splat(0x03) }, std.mem.readInt(u256, &keys[0], .big)));
}

test "AccessListManager.snapshot leaks nothing under allocation failure" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, struct {
        fn run(allocator: Allocator) !void {
            var manager = AccessListManager.init(allocator);
            defer manager.deinit();
            const a = Address{ .bytes = @splat(0xaa) };
            _ = try manager.accessAddress(a);
            _ = try manager.accessAddress(Address{ .bytes = @splat(0xbb) });
            _ = try manager.accessStorageSlot(a, 1);
            _ = try manager.accessStorageSlot(a, 2);
            var snap = try manager.snapshot();
            defer snap.deinit();
            try std.testing.expectEqual(@as(u32, 2), snap.addresses.count());
            try std.testing.expectEqual(@as(usize, 2), snap.slots.count());
        }
    }.run, .{});
}
