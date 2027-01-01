//! State root and read parity across commit, reopen, and rollback.
//!
//! `MemoryStateBackend` plays the database: it outlives every `StateManager`.
//! "Reopen" destroys the manager, with its overlay, undo logs, and read caches,
//! and attaches a new one to the same backend. No on-disk backend exists in
//! this package, so these tests do not cover fsync, crash recovery, or
//! database encoding.
//!
//! Each state is compared with a literal model three ways: a root computed
//! from the backend's contents, a root computed only from `StateManager`
//! reads, and the individual reads.

const std = @import("std");
const primitives = @import("primitives");
const JournaledState = @import("JournaledState.zig");
const StateBackendMod = @import("StateBackend.zig");
const StateCache = @import("StateCache.zig");
const StateManager = @import("StateManager.zig").StateManager;

const testing = std.testing;
const Address = primitives.Address;
const MemoryBackend = StateBackendMod.MemoryBackend;
const state_backend_enabled = JournaledState.state_backend_enabled;

const max_word = std.math.maxInt(u256);
const code_a = [_]u8{ 0x60, 0x01, 0x60, 0x02, 0x01 };
const code_b = [_]u8{ 0x60, 0xff };
const code_c = [_]u8{ 0x5b, 0x00 };

const eoa = testAddress(0xa1);
const contract = testAddress(0xb2);
const recreated = testAddress(0xc3);
const removed = testAddress(0xd4);
const created = testAddress(0xe5);
const wiped = testAddress(0xf6);

/// Every address and slot any test writes, so stale state cannot hide.
const all_addresses = [_]Address{ eoa, contract, recreated, removed, created, wiped };
const all_slots = [_]u256{ 0, 1, 2, 5, 6, max_word };

const Slot = struct { key: u256, value: u256 };
const ExpectedAccount = struct {
    address: Address,
    nonce: u64 = 0,
    balance: u256 = 0,
    code: []const u8 = &.{},
    slots: []const Slot = &.{},
};

const genesis_state = [_]ExpectedAccount{
    .{ .address = eoa, .nonce = 1, .balance = 1000 },
    .{ .address = contract, .nonce = 1, .balance = 5, .code = &code_a, .slots = &.{
        .{ .key = 0, .value = 0x2a },
        .{ .key = 1, .value = 0x80 },
        .{ .key = max_word, .value = max_word },
    } },
    .{ .address = recreated, .nonce = 7, .balance = 1 << 128, .code = &code_b, .slots = &.{
        .{ .key = 5, .value = 0xabc },
    } },
    .{ .address = removed, .balance = 9, .slots = &.{.{ .key = 1, .value = 4 }} },
    .{ .address = wiped, .nonce = 3, .code = &code_a, .slots = &.{
        .{ .key = 0, .value = 1 },
        .{ .key = 5, .value = 2 },
    } },
};

/// `genesis_state` after `applyBlock`.
const block_state = [_]ExpectedAccount{
    .{ .address = eoa, .nonce = 2, .balance = 900 },
    .{ .address = contract, .nonce = 1, .balance = 5, .code = &code_a, .slots = &.{
        .{ .key = 1, .value = 0x81 },
        .{ .key = 2, .value = 7 },
        .{ .key = max_word, .value = max_word },
    } },
    .{ .address = recreated, .nonce = 1, .balance = 3, .code = &code_c, .slots = &.{
        .{ .key = 6, .value = 1 },
    } },
    .{ .address = created, .nonce = 1, .balance = 100, .code = &code_b },
    .{ .address = wiped, .nonce = 3, .code = &code_a, .slots = &.{.{ .key = 5, .value = 9 }} },
};

fn testAddress(byte: u8) Address {
    return .{ .bytes = [_]u8{byte} ++ @as([19]u8, @splat(0)) };
}

fn addressEql(a: Address, b: Address) bool {
    return std.mem.eql(u8, &a.bytes, &b.bytes);
}

/// Update an account, a changed slot, a zeroed slot, a new slot, a deleted and
/// re-created contract, a deleted account, a new contract, and a storage wipe.
fn applyBlock(manager: *StateManager) !void {
    try manager.setNonce(eoa, 2);
    try manager.setBalance(eoa, 900);

    try manager.setStorage(contract, 0, 0);
    try manager.setStorage(contract, 1, 0x81);
    try manager.setStorage(contract, 2, 7);

    try manager.deleteAccount(recreated);
    try manager.setNonce(recreated, 1);
    try manager.setBalance(recreated, 3);
    try manager.setCode(recreated, &code_c);
    try manager.setStorage(recreated, 6, 1);

    try manager.deleteAccount(removed);

    try manager.setNonce(created, 1);
    try manager.setBalance(created, 100);
    try manager.setCode(created, &code_b);

    try manager.markStorageCleared(wiped);
    try manager.setStorage(wiped, 5, 9);
}

/// Writes that must leave no trace once rolled back.
fn applyAbandonedWrites(manager: *StateManager) !void {
    try manager.setBalance(eoa, 1);
    try manager.setCode(eoa, &code_b);
    try manager.setStorage(contract, 1, 0xdead);
    try manager.deleteAccount(contract);
    try manager.markStorageCleared(recreated);
    try manager.setStorage(recreated, 5, 0xbeef);
    try manager.setBalance(removed, 77);
    try manager.deleteAccount(created);
    try manager.setStorage(wiped, 0, 0xf00d);
}

/// Destroying the previous manager and calling this models a process restart.
fn openManager(memory: *MemoryBackend) !StateManager {
    var manager = try StateManager.init(testing.allocator, null);
    manager.attachBackend(memory.backend());
    return manager;
}

fn removeBackendStorage(memory: *MemoryBackend, address: Address) void {
    var keys = memory.storage.keyIterator();
    while (keys.next()) |key| {
        const found = key.*;
        if (!addressEql(found.address, address)) continue;
        _ = memory.storage.remove(found);
        keys = memory.storage.keyIterator(); // removal invalidates the iterator
    }
}

/// Persist the overlay in the order `README.md` documents, then drop it.
fn persistOverlay(manager: *StateManager, memory: *MemoryBackend) !void {
    var deleted = manager.deletedAccounts();
    while (deleted.next()) |address| {
        removeBackendStorage(memory, address.*);
        memory.removeAccount(address.*);
    }
    var cleared = manager.clearedStorageAccounts();
    while (cleared.next()) |address| removeBackendStorage(memory, address.*);

    var accounts = manager.dirtyAccounts();
    while (accounts.next()) |entry| try memory.putAccount(entry.key_ptr.*, entry.value_ptr.*);

    var storage = manager.dirtyStorage();
    while (storage.next()) |entry| try memory.putStorage(entry.address, entry.slot, entry.value);

    // `setCode` does not update the account's `code_hash`, so the persisting
    // caller must, including for accounts whose only write was code.
    var code = manager.dirtyCode();
    while (code.next()) |entry| {
        var account = memory.accounts.get(entry.key_ptr.*) orelse StateCache.AccountState.init();
        account.code_hash = try memory.putCode(entry.value_ptr.*);
        try memory.putAccount(entry.key_ptr.*, account);
    }
    manager.resetOverlay();
}

fn storageRoot(slots: []const Slot) ![32]u8 {
    var trie = primitives.Trie.init(testing.allocator);
    defer trie.deinit();
    for (slots) |slot| {
        if (slot.value == 0) continue;
        var key: [32]u8 = undefined;
        std.mem.writeInt(u256, &key, slot.key, .big);
        var word: [32]u8 = undefined;
        std.mem.writeInt(u256, &word, slot.value, .big);
        const len = (@as(usize, 256) - @clz(slot.value) + 7) / 8;
        const encoded = try primitives.Rlp.encodeBytes(testing.allocator, word[word.len - len ..]);
        defer testing.allocator.free(encoded);
        const hashed_key = primitives.Hash.keccak256(&key);
        try trie.put(&hashed_key, encoded);
    }
    return trie.root_hash() orelse primitives.State.EMPTY_TRIE_ROOT;
}

fn putAccountLeaf(
    trie: *primitives.Trie,
    address: Address,
    nonce: u64,
    balance: u256,
    code_hash: [32]u8,
    slots: []const Slot,
) !void {
    const account = primitives.AccountState.AccountState.from(.{
        .nonce = nonce,
        .balance = balance,
        .storage_root = try storageRoot(slots),
        .code_hash = code_hash,
    });
    const encoded = try account.rlpEncode(testing.allocator);
    defer testing.allocator.free(encoded);
    const hashed_address = primitives.Hash.keccak256(&address.bytes);
    try trie.put(&hashed_address, encoded);
}

fn modelRoot(expected: []const ExpectedAccount) ![32]u8 {
    var trie = primitives.Trie.init(testing.allocator);
    defer trie.deinit();
    for (expected) |account| {
        const code_hash = primitives.Hash.keccak256(account.code);
        try putAccountLeaf(&trie, account.address, account.nonce, account.balance, code_hash, account.slots);
    }
    return trie.root_hash() orelse primitives.State.EMPTY_TRIE_ROOT;
}

/// Root of what is stored, read without going through a `StateManager`.
fn backendRoot(memory: *MemoryBackend) ![32]u8 {
    // A slot whose account is gone would be invisible to the root.
    var keys = memory.storage.keyIterator();
    while (keys.next()) |key| try testing.expect(memory.accounts.contains(key.address));

    var trie = primitives.Trie.init(testing.allocator);
    defer trie.deinit();
    var accounts = memory.accounts.iterator();
    while (accounts.next()) |entry| {
        var slots = std.ArrayList(Slot).empty;
        defer slots.deinit(testing.allocator);
        var storage = memory.storage.iterator();
        while (storage.next()) |slot| {
            if (!addressEql(slot.key_ptr.address, entry.key_ptr.*)) continue;
            try slots.append(testing.allocator, .{ .key = slot.key_ptr.slot, .value = slot.value_ptr.* });
        }
        // The backend stores ZERO for "no code"; the trie needs keccak256("").
        const account = entry.value_ptr.*;
        const has_code = !std.mem.eql(u8, &account.code_hash, &primitives.Hash.ZERO);
        const code_hash = if (has_code) account.code_hash else primitives.State.EMPTY_CODE_HASH;
        if (has_code) try testing.expect(memory.code.contains(code_hash));
        try putAccountLeaf(&trie, entry.key_ptr.*, account.nonce, account.balance, code_hash, slots.items);
    }
    return trie.root_hash() orelse primitives.State.EMPTY_TRIE_ROOT;
}

/// Root of what a caller sees through `StateManager`'s read accessors.
fn managerRoot(manager: *StateManager) ![32]u8 {
    var trie = primitives.Trie.init(testing.allocator);
    defer trie.deinit();
    for (all_addresses) |address| {
        if (try manager.accountPresence(address) == .absent) continue;
        var slots: [all_slots.len]Slot = undefined;
        for (all_slots, 0..) |key, i| {
            slots[i] = .{ .key = key, .value = try manager.getStorage(address, key) };
        }
        const code_hash = primitives.Hash.keccak256(try manager.getCode(address));
        const nonce = try manager.getNonce(address);
        const balance = try manager.getBalance(address);
        try putAccountLeaf(&trie, address, nonce, balance, code_hash, &slots);
    }
    return trie.root_hash() orelse primitives.State.EMPTY_TRIE_ROOT;
}

fn expectReads(manager: *StateManager, expected: []const ExpectedAccount) !void {
    for (all_addresses) |address| {
        var want = ExpectedAccount{ .address = address };
        var exists = false;
        for (expected) |account| {
            if (!addressEql(account.address, address)) continue;
            want = account;
            exists = true;
        }
        const presence = try manager.accountPresence(address);
        try testing.expectEqual(exists, presence == .non_empty);
        try testing.expectEqual(!exists, presence == .absent);
        try testing.expectEqual(want.nonce, try manager.getNonce(address));
        try testing.expectEqual(want.balance, try manager.getBalance(address));
        try testing.expectEqualSlices(u8, want.code, try manager.getCode(address));
        for (all_slots) |key| {
            var value: u256 = 0;
            for (want.slots) |slot| {
                if (slot.key == key) value = slot.value;
            }
            try testing.expectEqual(value, try manager.getStorage(address, key));
            try testing.expectEqual(value, try manager.getStorageReadOnly(address, key));
        }
    }
}

fn expectManagerState(manager: *StateManager, expected: []const ExpectedAccount) !void {
    try expectReads(manager, expected);
    const want = try modelRoot(expected);
    const got = try managerRoot(manager);
    try testing.expectEqualSlices(u8, &want, &got);
}

/// Check the backend's root, then the same state through a reopened manager.
fn expectReopenedState(memory: *MemoryBackend, expected: []const ExpectedAccount) !void {
    const want = try modelRoot(expected);
    const got = try backendRoot(memory);
    try testing.expectEqualSlices(u8, &want, &got);

    var manager = try openManager(memory);
    defer manager.deinit();
    try expectManagerState(&manager, expected);
}

fn expectNothingDirty(manager: *StateManager) !void {
    var accounts = manager.dirtyAccounts();
    try testing.expect(accounts.next() == null);
    var storage = manager.dirtyStorage();
    try testing.expect(storage.next() == null);
    var code = manager.dirtyCode();
    try testing.expect(code.next() == null);
    var cleared = manager.clearedStorageAccounts();
    try testing.expect(cleared.next() == null);
    var deleted = manager.deletedAccounts();
    try testing.expect(deleted.next() == null);
}

/// Write `genesis_state` through a manager, persist it, and close the manager.
fn seedGenesis(memory: *MemoryBackend) !void {
    var manager = try openManager(memory);
    defer manager.deinit();
    for (genesis_state) |account| {
        try manager.setNonce(account.address, account.nonce);
        try manager.setBalance(account.address, account.balance);
        if (account.code.len > 0) try manager.setCode(account.address, account.code);
        for (account.slots) |slot| try manager.setStorage(account.address, slot.key, slot.value);
    }
    try persistOverlay(&manager, memory);
}

test "StateBackend parity - a committed block keeps its root and reads after reopen" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    var memory = MemoryBackend.init(testing.allocator);
    defer memory.deinit();
    try seedGenesis(&memory);
    try expectReopenedState(&memory, &genesis_state);

    {
        var manager = try openManager(&memory);
        defer manager.deinit();
        try manager.checkpoint();
        try applyBlock(&manager);
        try expectManagerState(&manager, &block_state);
        manager.commit();
        try expectManagerState(&manager, &block_state);

        // Commit closes a checkpoint; only the persisting caller moves the backend.
        try expectReopenedState(&memory, &genesis_state);
        try persistOverlay(&manager, &memory);
        try expectNothingDirty(&manager);
        try expectManagerState(&manager, &block_state);
    }
    try expectReopenedState(&memory, &block_state);
}

test "StateBackend parity - a reverted block restores the committed root and persists nothing" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    var memory = MemoryBackend.init(testing.allocator);
    defer memory.deinit();
    try seedGenesis(&memory);

    {
        var manager = try openManager(&memory);
        defer manager.deinit();
        try manager.checkpoint();
        try applyBlock(&manager);
        try expectManagerState(&manager, &block_state);
        manager.revert();
        try expectManagerState(&manager, &genesis_state);
        try expectNothingDirty(&manager);
        try persistOverlay(&manager, &memory);
    }
    try expectReopenedState(&memory, &genesis_state);
}

test "StateBackend parity - a rolled back transaction leaves no trace in the committed block" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    var memory = MemoryBackend.init(testing.allocator);
    defer memory.deinit();
    try seedGenesis(&memory);

    {
        var manager = try openManager(&memory);
        defer manager.deinit();
        try manager.checkpoint();
        try applyBlock(&manager);

        // The inner commit must not survive a revert to the outer snapshot.
        const snapshot = try manager.snapshot();
        try manager.checkpoint();
        try applyAbandonedWrites(&manager);
        manager.commit();
        const abandoned = try managerRoot(&manager);
        const want = try modelRoot(&block_state);
        try testing.expect(!std.mem.eql(u8, &want, &abandoned));
        try manager.revertToSnapshot(snapshot);

        try expectManagerState(&manager, &block_state);
        manager.commit();
        try persistOverlay(&manager, &memory);
    }
    try expectReopenedState(&memory, &block_state);
}

test "StateBackend parity - closing without persisting reopens at the last persisted root" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    var memory = MemoryBackend.init(testing.allocator);
    defer memory.deinit();
    try seedGenesis(&memory);

    {
        var manager = try openManager(&memory);
        defer manager.deinit();
        try manager.checkpoint();
        try applyBlock(&manager);
        manager.commit();
    }
    try expectReopenedState(&memory, &genesis_state);
}
