//! StateBackend - Read-only persistent state source for JournaledState
//!
//! A `StateBackend` is a type-erased handle (pointer + vtable) to committed
//! state that lives outside the in-memory overlay, typically a disk database.
//! `JournaledState` consults it on overlay misses and keeps the results in
//! per-block read caches that never enter the overlay or its undo logs.
//!
//! The interface is read-only. Persisting a block's writes is the caller's
//! job: iterate `JournaledState.dirtyAccounts()` and friends, write them to
//! the database, then call `JournaledState.resetOverlay()`.
//!
//! ## Ownership
//! - The backend does not own `ptr`; the implementer controls its lifetime
//!   and must keep it alive while attached.
//! - `getCode` appends bytecode to a caller-owned `std.ArrayList(u8)` using
//!   the caller's allocator. The backend keeps no reference to it.
//!
//! ## Usage
//! ```zig
//! const state_manager = @import("state-manager");
//!
//! var memory = state_manager.MemoryStateBackend.init(allocator);
//! defer memory.deinit();
//!
//! var state = try state_manager.JournaledState.init(allocator, null);
//! defer state.deinit();
//! state.attachBackend(memory.backend());
//! ```

const std = @import("std");
const primitives = @import("primitives");
const StateCache = @import("StateCache.zig");

/// Errors a backend may return.
/// - `Io`: the underlying store failed to read.
/// - `Corrupt`: stored data failed to decode or violated an invariant.
/// - `OutOfMemory`: an allocation failed.
pub const Error = error{ Io, Corrupt, OutOfMemory };

/// Existence classification of an account.
/// - `absent`: no account at this address.
/// - `empty`: account exists with nonce 0, balance 0, and no code (EIP-161 empty).
/// - `non_empty`: account exists with a nonzero nonce, nonzero balance, or code.
pub const AccountPresence = enum { absent, empty, non_empty };

/// Type-erased read-only state source.
pub const StateBackend = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        /// Return the stored account, or `null` if no account exists.
        getAccount: *const fn (ptr: *anyopaque, address: primitives.Address) Error!?StateCache.AccountState,
        /// Return the stored slot value, or 0 if the slot is unset.
        getStorage: *const fn (ptr: *anyopaque, address: primitives.Address, slot: u256) Error!u256,
        /// Append the bytecode stored under `code_hash` to `out` and return
        /// `true`, or return `false` and leave `out` untouched if unknown.
        getCode: *const fn (ptr: *anyopaque, code_hash: [32]u8, out: *std.ArrayList(u8), allocator: std.mem.Allocator) Error!bool,
        /// Return whether the account has at least one nonzero storage slot.
        hasStorage: *const fn (ptr: *anyopaque, address: primitives.Address) Error!bool,
    };

    pub fn getAccount(self: StateBackend, address: primitives.Address) Error!?StateCache.AccountState {
        return self.vtable.getAccount(self.ptr, address);
    }

    pub fn getStorage(self: StateBackend, address: primitives.Address, slot: u256) Error!u256 {
        return self.vtable.getStorage(self.ptr, address, slot);
    }

    pub fn getCode(self: StateBackend, code_hash: [32]u8, out: *std.ArrayList(u8), allocator: std.mem.Allocator) Error!bool {
        return self.vtable.getCode(self.ptr, code_hash, out, allocator);
    }

    pub fn hasStorage(self: StateBackend, address: primitives.Address) Error!bool {
        return self.vtable.hasStorage(self.ptr, address);
    }
};

/// In-memory `StateBackend` implementation.
///
/// Serves as the reference implementation of the vtable contract and as a
/// test double: it counts every vtable call and can be told to fail.
pub const MemoryBackend = struct {
    const StorageKey = struct { address: primitives.Address, slot: u256 };

    allocator: std.mem.Allocator,
    accounts: std.AutoHashMap(primitives.Address, StateCache.AccountState),
    storage: std.AutoHashMap(StorageKey, u256),
    /// code_hash -> owned bytecode
    code: std.AutoHashMap([32]u8, []u8),

    /// Vtable call counters.
    account_reads: usize = 0,
    storage_reads: usize = 0,
    code_reads: usize = 0,
    has_storage_reads: usize = 0,

    /// When set, every vtable call returns this error.
    fail_with: ?Error = null,

    pub fn init(allocator: std.mem.Allocator) MemoryBackend {
        return .{
            .allocator = allocator,
            .accounts = std.AutoHashMap(primitives.Address, StateCache.AccountState).init(allocator),
            .storage = std.AutoHashMap(StorageKey, u256).init(allocator),
            .code = std.AutoHashMap([32]u8, []u8).init(allocator),
        };
    }

    pub fn deinit(self: *MemoryBackend) void {
        var it = self.code.valueIterator();
        while (it.next()) |bytes| self.allocator.free(bytes.*);
        self.code.deinit();
        self.storage.deinit();
        self.accounts.deinit();
    }

    /// Return the type-erased handle. `self` must outlive every use of it.
    pub fn backend(self: *MemoryBackend) StateBackend {
        return .{ .ptr = self, .vtable = &vtable };
    }

    pub fn putAccount(self: *MemoryBackend, address: primitives.Address, account: StateCache.AccountState) !void {
        try self.accounts.put(address, account);
    }

    pub fn removeAccount(self: *MemoryBackend, address: primitives.Address) void {
        _ = self.accounts.remove(address);
    }

    /// Store a slot value. Zero removes the slot, matching trie semantics.
    pub fn putStorage(self: *MemoryBackend, address: primitives.Address, slot: u256, value: u256) !void {
        const key = StorageKey{ .address = address, .slot = slot };
        if (value == 0) {
            _ = self.storage.remove(key);
            return;
        }
        try self.storage.put(key, value);
    }

    /// Store a copy of `bytes` under keccak256(bytes) and return that hash.
    pub fn putCode(self: *MemoryBackend, bytes: []const u8) ![32]u8 {
        const hash = primitives.Hash.keccak256(bytes);
        const gop = try self.code.getOrPut(hash);
        if (gop.found_existing) return hash;
        errdefer _ = self.code.remove(hash);
        gop.value_ptr.* = try self.allocator.dupe(u8, bytes);
        return hash;
    }

    const vtable = StateBackend.VTable{
        .getAccount = getAccount,
        .getStorage = getStorage,
        .getCode = getCode,
        .hasStorage = hasStorage,
    };

    fn getAccount(ptr: *anyopaque, address: primitives.Address) Error!?StateCache.AccountState {
        const self: *MemoryBackend = @ptrCast(@alignCast(ptr));
        self.account_reads += 1;
        if (self.fail_with) |err| return err;
        return self.accounts.get(address);
    }

    fn getStorage(ptr: *anyopaque, address: primitives.Address, slot: u256) Error!u256 {
        const self: *MemoryBackend = @ptrCast(@alignCast(ptr));
        self.storage_reads += 1;
        if (self.fail_with) |err| return err;
        return self.storage.get(.{ .address = address, .slot = slot }) orelse 0;
    }

    fn getCode(ptr: *anyopaque, code_hash: [32]u8, out: *std.ArrayList(u8), allocator: std.mem.Allocator) Error!bool {
        const self: *MemoryBackend = @ptrCast(@alignCast(ptr));
        self.code_reads += 1;
        if (self.fail_with) |err| return err;
        const bytes = self.code.get(code_hash) orelse return false;
        try out.appendSlice(allocator, bytes);
        return true;
    }

    fn hasStorage(ptr: *anyopaque, address: primitives.Address) Error!bool {
        const self: *MemoryBackend = @ptrCast(@alignCast(ptr));
        self.has_storage_reads += 1;
        if (self.fail_with) |err| return err;
        var it = self.storage.keyIterator();
        while (it.next()) |key| {
            if (std.mem.eql(u8, &key.address.bytes, &address.bytes)) return true;
        }
        return false;
    }
};

// Tests
const testing = std.testing;

fn testAddress(byte: u8) primitives.Address {
    return .{ .bytes = [_]u8{byte} ++ @as([19]u8, @splat(0)) };
}

test "StateBackend - getAccount returns null for absent and the stored account otherwise" {
    var memory = MemoryBackend.init(testing.allocator);
    defer memory.deinit();
    const backend = memory.backend();

    try testing.expectEqual(@as(?StateCache.AccountState, null), try backend.getAccount(testAddress(0x01)));

    try memory.putAccount(testAddress(0x01), .{
        .nonce = 3,
        .balance = 77,
        .code_hash = primitives.Hash.ZERO,
        .storage_root = primitives.Hash.ZERO,
    });
    const account = (try backend.getAccount(testAddress(0x01))).?;
    try testing.expectEqual(@as(u64, 3), account.nonce);
    try testing.expectEqual(@as(u256, 77), account.balance);

    // An existing all-zero account is distinct from an absent one
    try memory.putAccount(testAddress(0x02), StateCache.AccountState.init());
    try testing.expect((try backend.getAccount(testAddress(0x02))) != null);
    try testing.expectEqual(@as(usize, 3), memory.account_reads);

    memory.removeAccount(testAddress(0x01));
    try testing.expectEqual(@as(?StateCache.AccountState, null), try backend.getAccount(testAddress(0x01)));
}

test "StateBackend - getStorage returns 0 for unset slots and isolates addresses" {
    var memory = MemoryBackend.init(testing.allocator);
    defer memory.deinit();
    const backend = memory.backend();

    try memory.putStorage(testAddress(0x01), 5, 0xabc);
    try memory.putStorage(testAddress(0x01), std.math.maxInt(u256), 1);

    try testing.expectEqual(@as(u256, 0xabc), try backend.getStorage(testAddress(0x01), 5));
    try testing.expectEqual(@as(u256, 1), try backend.getStorage(testAddress(0x01), std.math.maxInt(u256)));
    try testing.expectEqual(@as(u256, 0), try backend.getStorage(testAddress(0x01), 6));
    try testing.expectEqual(@as(u256, 0), try backend.getStorage(testAddress(0x02), 5));
    try testing.expectEqual(@as(usize, 4), memory.storage_reads);
}

test "StateBackend - getCode appends bytecode to the caller's list and reports misses" {
    var memory = MemoryBackend.init(testing.allocator);
    defer memory.deinit();
    const backend = memory.backend();

    const bytecode = [_]u8{ 0x60, 0x01, 0x60, 0x02, 0x01 };
    const hash = try memory.putCode(&bytecode);
    try testing.expectEqualSlices(u8, &primitives.Hash.keccak256(&bytecode), &hash);
    // Storing the same bytecode twice is idempotent
    try testing.expectEqualSlices(u8, &hash, &(try memory.putCode(&bytecode)));

    var out = std.ArrayList(u8).empty;
    defer out.deinit(testing.allocator);

    try testing.expect(try backend.getCode(hash, &out, testing.allocator));
    try testing.expectEqualSlices(u8, &bytecode, out.items);

    // A miss leaves `out` untouched
    try testing.expect(!try backend.getCode(@as([32]u8, @splat(0xff)), &out, testing.allocator));
    try testing.expectEqualSlices(u8, &bytecode, out.items);
    try testing.expectEqual(@as(usize, 2), memory.code_reads);
}

test "StateBackend - hasStorage is true only for accounts with a nonzero slot" {
    var memory = MemoryBackend.init(testing.allocator);
    defer memory.deinit();
    const backend = memory.backend();

    try testing.expect(!try backend.hasStorage(testAddress(0x01)));

    try memory.putStorage(testAddress(0x01), 9, 1);
    try testing.expect(try backend.hasStorage(testAddress(0x01)));
    try testing.expect(!try backend.hasStorage(testAddress(0x02)));

    // Writing zero removes the slot
    try memory.putStorage(testAddress(0x01), 9, 0);
    try testing.expect(!try backend.hasStorage(testAddress(0x01)));
    try testing.expectEqual(@as(usize, 4), memory.has_storage_reads);
}

test "StateBackend - every vtable entry propagates backend errors" {
    var memory = MemoryBackend.init(testing.allocator);
    defer memory.deinit();
    const backend = memory.backend();

    var out = std.ArrayList(u8).empty;
    defer out.deinit(testing.allocator);

    for ([_]Error{ error.Io, error.Corrupt, error.OutOfMemory }) |err| {
        memory.fail_with = err;
        try testing.expectError(err, backend.getAccount(testAddress(0x01)));
        try testing.expectError(err, backend.getStorage(testAddress(0x01), 0));
        try testing.expectError(err, backend.getCode(@as([32]u8, @splat(0)), &out, testing.allocator));
        try testing.expectError(err, backend.hasStorage(testAddress(0x01)));
    }
    try testing.expectEqual(@as(usize, 0), out.items.len);
}

test "StateBackend - getCode surfaces OutOfMemory from the caller's allocator without leaking" {
    var memory = MemoryBackend.init(testing.allocator);
    defer memory.deinit();
    const backend = memory.backend();
    const hash = try memory.putCode(&@as([64]u8, @splat(0xfe)));

    var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    var out = std.ArrayList(u8).empty;
    defer out.deinit(failing.allocator());
    try testing.expectError(error.OutOfMemory, backend.getCode(hash, &out, failing.allocator()));
    try testing.expectEqual(@as(usize, 0), out.items.len);
}

test "StateBackend - handle is a plain copyable pointer pair" {
    var memory = MemoryBackend.init(testing.allocator);
    defer memory.deinit();
    try memory.putStorage(testAddress(0x01), 1, 2);

    const a = memory.backend();
    const b = a;
    try testing.expectEqual(a.ptr, b.ptr);
    try testing.expectEqual(a.vtable, b.vtable);
    try testing.expectEqual(@as(u256, 2), try b.getStorage(testAddress(0x01), 1));
}
