//! StateCache - Per-type caching with checkpoint/revert for state management
//!
//! Implements three separate caches for different state types:
//! - AccountCache: Account state (nonce, balance, codeHash, storageRoot)
//! - StorageCache: Per-address storage slot values
//! - ContractCache: Contract bytecode
//!
//! Each cache supports journaled state with checkpoint/revert/commit operations.
//!
//! ## Checkpoint Strategy
//! - checkpoint(): Pushes current state to stack (shallow copy of maps)
//! - revert(): Pops stack and restores previous state (discards changes)
//! - commit(): Pops stack but keeps current state (finalizes changes)
//!
//! ## Usage
//! ```zig
//! const StateCache = @import("state-manager").StateCache;
//!
//! var cache = try StateCache.init(allocator);
//! defer cache.deinit();
//!
//! // Make changes
//! try cache.putAccount(address, account);
//!
//! // Checkpoint before transaction
//! try cache.checkpoint();
//!
//! // More changes...
//! try cache.putAccount(address2, account2);
//!
//! // Revert on failure
//! cache.revert();  // Restores to checkpoint
//!
//! // Or commit on success
//! cache.commit();  // Finalizes changes
//! ```

const std = @import("std");
const primitives = @import("primitives");
const Address = primitives.Address;
const Hash = primitives.Hash;

/// Account state structure
pub const AccountState = struct {
    nonce: u64,
    balance: u256,
    code_hash: Hash.Hash,
    storage_root: Hash.Hash,

    pub fn init() AccountState {
        return .{
            .nonce = 0,
            .balance = 0,
            .code_hash = Hash.ZERO,
            .storage_root = Hash.ZERO,
        };
    }
};

/// Storage key (address + slot)
pub const StorageKey = struct {
    address: Address,
    slot: u256,

    pub fn hash(self: StorageKey) u64 {
        var hasher = std.hash.Wyhash.init(0);
        hasher.update(&self.address);
        const slot_bytes = std.mem.asBytes(&self.slot);
        hasher.update(slot_bytes);
        return hasher.final();
    }

    pub fn eql(a: StorageKey, b: StorageKey) bool {
        return std.mem.eql(u8, &a.address, &b.address) and a.slot == b.slot;
    }
};

/// Account cache with O(1) undo-log checkpointing
pub const AccountCache = struct {
    const UndoEntry = struct {
        address: Address,
        prev: ?AccountState,
    };

    allocator: std.mem.Allocator,
    cache: std.AutoHashMap(Address, AccountState),
    checkpoints: std.ArrayList(usize),
    undo_log: std.ArrayList(UndoEntry),

    pub fn init(allocator: std.mem.Allocator) !AccountCache {
        return .{
            .allocator = allocator,
            .cache = std.AutoHashMap(Address, AccountState).init(allocator),
            .checkpoints = .empty,
            .undo_log = .empty,
        };
    }

    pub fn deinit(self: *AccountCache) void {
        self.cache.deinit();
        self.checkpoints.deinit(self.allocator);
        self.undo_log.deinit(self.allocator);
    }

    pub fn get(self: *AccountCache, address: Address) ?AccountState {
        return self.cache.get(address);
    }

    pub fn put(self: *AccountCache, address: Address, account: AccountState) !void {
        if (self.checkpoints.items.len > 0) {
            try self.undo_log.ensureUnusedCapacity(self.allocator, 1);
            const gop = try self.cache.getOrPut(address);
            const prev: ?AccountState = if (gop.found_existing) gop.value_ptr.* else null;
            gop.value_ptr.* = account;
            self.undo_log.appendAssumeCapacity(.{ .address = address, .prev = prev });
        } else {
            try self.cache.put(address, account);
        }
    }

    pub fn has(self: *AccountCache, address: Address) bool {
        return self.cache.contains(address);
    }

    /// Reserve undo space so the next `deleteAssumeCapacity` cannot fail.
    pub fn ensureDeleteCapacity(self: *AccountCache) !void {
        if (self.checkpoints.items.len > 0) try self.undo_log.ensureUnusedCapacity(self.allocator, 1);
    }

    /// Atomic: on `error.OutOfMemory` the cache is unchanged.
    pub fn delete(self: *AccountCache, address: Address) !bool {
        if (!self.cache.contains(address)) return false;
        try self.ensureDeleteCapacity();
        return self.deleteAssumeCapacity(address);
    }

    /// `delete` for callers that already called `ensureDeleteCapacity`.
    pub fn deleteAssumeCapacity(self: *AccountCache, address: Address) bool {
        if (self.checkpoints.items.len > 0) {
            const existing = self.cache.get(address) orelse return false;
            self.undo_log.appendAssumeCapacity(.{ .address = address, .prev = existing });
            _ = self.cache.remove(address);
            return true;
        }
        return self.cache.remove(address);
    }

    /// Reserve undo space so the next `clearAssumeCapacity` cannot fail.
    pub fn ensureClearCapacity(self: *AccountCache) !void {
        if (self.checkpoints.items.len > 0) try self.undo_log.ensureUnusedCapacity(self.allocator, self.cache.count());
    }

    /// Remove every entry, preserving undo history when checkpointed.
    /// Atomic: on `error.OutOfMemory` the cache is unchanged.
    pub fn clear(self: *AccountCache) !void {
        try self.ensureClearCapacity();
        self.clearAssumeCapacity();
    }

    /// `clear` for callers that already called `ensureClearCapacity`, or that
    /// hold no open checkpoint.
    pub fn clearAssumeCapacity(self: *AccountCache) void {
        if (self.checkpoints.items.len > 0) {
            var it = self.cache.iterator();
            while (it.next()) |entry| {
                self.undo_log.appendAssumeCapacity(.{ .address = entry.key_ptr.*, .prev = entry.value_ptr.* });
            }
        }
        self.cache.clearRetainingCapacity();
    }

    pub fn checkpoint(self: *AccountCache) !void {
        try self.checkpoints.append(self.allocator, self.undo_log.items.len);
    }

    pub fn revert(self: *AccountCache) void {
        const mark = self.checkpoints.pop() orelse return;
        while (self.undo_log.items.len > mark) {
            const entry = self.undo_log.pop().?;
            if (entry.prev) |prev| {
                self.cache.putAssumeCapacity(entry.address, prev);
            } else {
                _ = self.cache.remove(entry.address);
            }
        }
    }

    pub fn commit(self: *AccountCache) void {
        _ = self.checkpoints.pop() orelse return;
        if (self.checkpoints.items.len == 0) {
            self.undo_log.clearRetainingCapacity();
        }
    }

    /// Retire the oldest (bottom) checkpoint and discard any undo-log entries
    /// that precede the new oldest checkpoint.
    pub fn retireOldestCheckpoint(self: *AccountCache) void {
        if (self.checkpoints.items.len == 0) return;
        _ = self.checkpoints.orderedRemove(0);
        if (self.checkpoints.items.len == 0) {
            self.undo_log.clearRetainingCapacity();
            return;
        }
        const new_base = self.checkpoints.items[0];
        if (new_base > 0) {
            const remaining = self.undo_log.items.len - new_base;
            std.mem.copyForwards(UndoEntry, self.undo_log.items[0..remaining], self.undo_log.items[new_base..]);
            self.undo_log.items.len = remaining;
            for (self.checkpoints.items) |*cp| {
                cp.* -= new_base;
            }
        }
    }

    pub fn count(self: *AccountCache) usize {
        return self.cache.count();
    }

    pub fn iterator(self: *AccountCache) std.AutoHashMap(Address, AccountState).Iterator {
        return self.cache.iterator();
    }
};

/// Optional observer notified of storage slot mutations for incremental storage tries.
///
/// It tracks the overlay only. A `value` of 0 in `onSlot` means the slot is
/// zero or no longer in the overlay; a backend may still hold a value for it.
/// Callbacks run during a write or revert, so read state only after it returns.
pub const StorageObserver = struct {
    ctx: *anyopaque,
    onSlot: *const fn (ctx: *anyopaque, address: Address, slot: u256, value: u256) void,
    onInvalidateAddr: *const fn (ctx: *anyopaque, address: Address) void,
    onInvalidateAll: *const fn (ctx: *anyopaque) void,
};

/// Storage cache with O(1) undo-log checkpointing (address -> slot -> value)
pub const StorageCache = struct {
    const UndoEntry = union(enum) {
        slot: struct {
            address: Address,
            slot: u256,
            prev: ?u256,
        },
        new_account: Address,
        removed_account: struct {
            address: Address,
            slots: std.AutoHashMap(u256, u256),
        },
    };

    allocator: std.mem.Allocator,
    cache: std.AutoHashMap(Address, std.AutoHashMap(u256, u256)),
    cached_roots: std.AutoHashMap(Address, [32]u8),
    observer: ?StorageObserver = null,
    checkpoints: std.ArrayList(usize),
    undo_log: std.ArrayList(UndoEntry),

    pub fn init(allocator: std.mem.Allocator) !StorageCache {
        return .{
            .allocator = allocator,
            .cache = std.AutoHashMap(Address, std.AutoHashMap(u256, u256)).init(allocator),
            .cached_roots = std.AutoHashMap(Address, [32]u8).init(allocator),
            .observer = null,
            .checkpoints = .empty,
            .undo_log = .empty,
        };
    }

    pub fn deinit(self: *StorageCache) void {
        var it = self.cache.valueIterator();
        while (it.next()) |slots| {
            slots.deinit();
        }
        self.cache.deinit();
        self.cached_roots.deinit();

        for (self.undo_log.items) |*entry| {
            switch (entry.*) {
                .removed_account => |*rem| rem.slots.deinit(),
                else => {},
            }
        }
        self.undo_log.deinit(self.allocator);
        self.checkpoints.deinit(self.allocator);
    }

    pub inline fn getCachedRoot(self: *const StorageCache, address: Address) ?[32]u8 {
        return self.cached_roots.get(address);
    }

    pub inline fn setCachedRoot(self: *StorageCache, address: Address, root: [32]u8) void {
        self.cached_roots.put(address, root) catch {};
    }

    /// Drop what is derived from the storage of `address`: its cached root
    /// and the observer's view.
    pub fn invalidateAccount(self: *StorageCache, address: Address) void {
        _ = self.cached_roots.remove(address);
        if (self.observer) |obs| obs.onInvalidateAddr(obs.ctx, address);
    }

    pub fn get(self: *StorageCache, address: Address, slot: u256) ?u256 {
        const slots = self.cache.getPtr(address) orelse return null;
        return slots.get(slot);
    }

    pub fn put(self: *StorageCache, address: Address, slot: u256, value: u256) !void {
        const journaling = self.checkpoints.items.len > 0;
        if (journaling) {
            try self.undo_log.ensureUnusedCapacity(self.allocator, 2);
        }
        const result = try self.cache.getOrPut(address);
        const created_account = !result.found_existing;
        if (created_account) {
            result.value_ptr.* = std.AutoHashMap(u256, u256).init(self.allocator);
        }
        errdefer if (created_account) {
            if (self.cache.fetchRemove(address)) |removed| {
                var map = removed.value;
                map.deinit();
            }
        };
        const slot_gop = try result.value_ptr.getOrPut(slot);
        const prev: ?u256 = if (slot_gop.found_existing) slot_gop.value_ptr.* else null;
        slot_gop.value_ptr.* = value;
        if (prev == null or prev.? != value) {
            _ = self.cached_roots.remove(address);
            if (self.observer) |obs| obs.onSlot(obs.ctx, address, slot, value);
        }
        if (journaling) {
            if (created_account) {
                self.undo_log.appendAssumeCapacity(.{ .new_account = address });
            }
            self.undo_log.appendAssumeCapacity(.{ .slot = .{ .address = address, .slot = slot, .prev = prev } });
        }
    }

    pub fn has(self: *StorageCache, address: Address, slot: u256) bool {
        const slots = self.cache.getPtr(address) orelse return false;
        return slots.contains(slot);
    }

    /// Reserve undo space so the next `deleteAssumeCapacity` or `deleteAccountAssumeCapacity` cannot fail.
    pub fn ensureDeleteCapacity(self: *StorageCache) !void {
        if (self.checkpoints.items.len > 0) try self.undo_log.ensureUnusedCapacity(self.allocator, 1);
    }

    /// Atomic: on `error.OutOfMemory` the cache is unchanged.
    pub fn delete(self: *StorageCache, address: Address, slot: u256) !bool {
        if (!self.has(address, slot)) return false;
        try self.ensureDeleteCapacity();
        return self.deleteAssumeCapacity(address, slot);
    }

    /// `delete` for callers that already called `ensureDeleteCapacity`.
    pub fn deleteAssumeCapacity(self: *StorageCache, address: Address, slot: u256) bool {
        const slots = self.cache.getPtr(address) orelse return false;
        if (self.checkpoints.items.len > 0) {
            const prev = slots.get(slot) orelse return false;
            self.undo_log.appendAssumeCapacity(.{ .slot = .{ .address = address, .slot = slot, .prev = prev } });
            _ = slots.remove(slot);
            _ = self.cached_roots.remove(address);
            if (self.observer) |obs| obs.onSlot(obs.ctx, address, slot, 0);
            return true;
        }
        const removed = slots.remove(slot);
        if (removed) {
            _ = self.cached_roots.remove(address);
            if (self.observer) |obs| obs.onSlot(obs.ctx, address, slot, 0);
        }
        return removed;
    }

    /// Remove all cached storage slots for `address`, preserving undo history when checkpointed.
    /// Atomic: on `error.OutOfMemory` the cache is unchanged.
    pub fn deleteAccount(self: *StorageCache, address: Address) !void {
        if (self.cache.contains(address)) try self.ensureDeleteCapacity();
        self.deleteAccountAssumeCapacity(address);
    }

    /// `deleteAccount` for callers that already called `ensureDeleteCapacity`.
    pub fn deleteAccountAssumeCapacity(self: *StorageCache, address: Address) void {
        _ = self.cached_roots.remove(address);
        if (self.observer) |obs| obs.onInvalidateAddr(obs.ctx, address);
        if (self.checkpoints.items.len > 0) {
            if (self.cache.fetchRemove(address)) |entry| {
                self.undo_log.appendAssumeCapacity(.{
                    .removed_account = .{ .address = address, .slots = entry.value },
                });
            }
            return;
        }
        if (self.cache.fetchRemove(address)) |entry| {
            var slots = entry.value;
            slots.deinit();
        }
    }

    /// Zero all locally cached slots for `address`, preserving undo history when checkpointed.
    pub fn zeroAccountStorage(self: *StorageCache, address: Address) !void {
        const slots = self.cache.getPtr(address) orelse {
            _ = self.cached_roots.remove(address);
            if (self.observer) |obs| obs.onInvalidateAddr(obs.ctx, address);
            return;
        };
        const journaling = self.checkpoints.items.len > 0;
        if (journaling) {
            try self.undo_log.ensureUnusedCapacity(self.allocator, slots.count());
        }
        _ = self.cached_roots.remove(address);
        if (self.observer) |obs| obs.onInvalidateAddr(obs.ctx, address);
        if (journaling) {
            var it = slots.iterator();
            while (it.next()) |entry| {
                if (entry.value_ptr.* != 0) {
                    self.undo_log.appendAssumeCapacity(.{ .slot = .{
                        .address = address,
                        .slot = entry.key_ptr.*,
                        .prev = entry.value_ptr.*,
                    } });
                    entry.value_ptr.* = 0;
                }
            }
        } else {
            var values = slots.valueIterator();
            while (values.next()) |value| value.* = 0;
        }
    }

    /// Reserve undo space so the next `clearAssumeCapacity` cannot fail.
    pub fn ensureClearCapacity(self: *StorageCache) !void {
        if (self.checkpoints.items.len > 0) try self.undo_log.ensureUnusedCapacity(self.allocator, self.cache.count());
    }

    /// Remove every entry, preserving undo history when checkpointed.
    /// Atomic: on `error.OutOfMemory` the cache is unchanged.
    pub fn clear(self: *StorageCache) !void {
        try self.ensureClearCapacity();
        self.clearAssumeCapacity();
    }

    /// `clear` for callers that already called `ensureClearCapacity`, or that
    /// hold no open checkpoint.
    pub fn clearAssumeCapacity(self: *StorageCache) void {
        self.cached_roots.clearRetainingCapacity();
        if (self.observer) |obs| obs.onInvalidateAll(obs.ctx);
        if (self.checkpoints.items.len > 0) {
            var it = self.cache.iterator();
            while (it.next()) |entry| {
                self.undo_log.appendAssumeCapacity(.{
                    .removed_account = .{ .address = entry.key_ptr.*, .slots = entry.value_ptr.* },
                });
            }
            self.cache.clearRetainingCapacity();
            return;
        }
        var it = self.cache.valueIterator();
        while (it.next()) |slots| {
            slots.deinit();
        }
        self.cache.clearRetainingCapacity();
    }

    pub fn checkpoint(self: *StorageCache) !void {
        try self.checkpoints.append(self.allocator, self.undo_log.items.len);
    }

    pub fn revert(self: *StorageCache) void {
        const mark = self.checkpoints.pop() orelse return;
        while (self.undo_log.items.len > mark) {
            var entry = self.undo_log.pop().?;
            switch (entry) {
                .slot => |s| {
                    _ = self.cached_roots.remove(s.address);
                    if (self.observer) |obs| obs.onSlot(obs.ctx, s.address, s.slot, s.prev orelse 0);
                    if (s.prev) |prev| {
                        if (self.cache.getPtr(s.address)) |slots| {
                            slots.putAssumeCapacity(s.slot, prev);
                        }
                    } else if (self.cache.getPtr(s.address)) |slots| {
                        _ = slots.remove(s.slot);
                    }
                },
                .new_account => |address| {
                    _ = self.cached_roots.remove(address);
                    if (self.observer) |obs| obs.onInvalidateAddr(obs.ctx, address);
                    if (self.cache.fetchRemove(address)) |removed| {
                        var slots = removed.value;
                        slots.deinit();
                    }
                },
                .removed_account => |*rem| {
                    _ = self.cached_roots.remove(rem.address);
                    if (self.observer) |obs| obs.onInvalidateAddr(obs.ctx, rem.address);
                    if (self.cache.fetchRemove(rem.address)) |existing| {
                        var old_slots = existing.value;
                        old_slots.deinit();
                    }
                    self.cache.putAssumeCapacity(rem.address, rem.slots);
                },
            }
        }
    }

    pub fn commit(self: *StorageCache) void {
        _ = self.checkpoints.pop() orelse return;
        if (self.checkpoints.items.len == 0) {
            for (self.undo_log.items) |*entry| {
                switch (entry.*) {
                    .removed_account => |*rem| rem.slots.deinit(),
                    else => {},
                }
            }
            self.undo_log.clearRetainingCapacity();
        }
    }

    /// Retire the oldest (bottom) checkpoint and free any undo-log entries
    /// that precede the new oldest checkpoint.
    pub fn retireOldestCheckpoint(self: *StorageCache) void {
        if (self.checkpoints.items.len == 0) return;
        _ = self.checkpoints.orderedRemove(0);
        if (self.checkpoints.items.len == 0) {
            for (self.undo_log.items) |*entry| {
                switch (entry.*) {
                    .removed_account => |*rem| rem.slots.deinit(),
                    else => {},
                }
            }
            self.undo_log.clearRetainingCapacity();
            return;
        }
        const new_base = self.checkpoints.items[0];
        if (new_base > 0) {
            for (self.undo_log.items[0..new_base]) |*entry| {
                switch (entry.*) {
                    .removed_account => |*rem| rem.slots.deinit(),
                    else => {},
                }
            }
            const remaining = self.undo_log.items.len - new_base;
            std.mem.copyForwards(UndoEntry, self.undo_log.items[0..remaining], self.undo_log.items[new_base..]);
            self.undo_log.items.len = remaining;
            for (self.checkpoints.items) |*cp| {
                cp.* -= new_base;
            }
        }
    }

    pub fn count(self: *StorageCache) usize {
        var total: usize = 0;
        var it = self.cache.valueIterator();
        while (it.next()) |slots| {
            total += slots.count();
        }
        return total;
    }
};

/// Contract code cache with O(1) undo-log checkpointing
pub const ContractCache = struct {
    const UndoEntry = struct {
        address: Address,
        prev: ?[]const u8,
    };

    allocator: std.mem.Allocator,
    cache: std.AutoHashMap(Address, []const u8),
    cached_code_hashes: std.AutoHashMap(Address, [32]u8),
    checkpoints: std.ArrayList(usize),
    undo_log: std.ArrayList(UndoEntry),

    pub fn init(allocator: std.mem.Allocator) !ContractCache {
        return .{
            .allocator = allocator,
            .cache = std.AutoHashMap(Address, []const u8).init(allocator),
            .cached_code_hashes = std.AutoHashMap(Address, [32]u8).init(allocator),
            .checkpoints = .empty,
            .undo_log = .empty,
        };
    }

    pub fn deinit(self: *ContractCache) void {
        var it = self.cache.valueIterator();
        while (it.next()) |code| {
            self.allocator.free(code.*);
        }
        self.cache.deinit();
        self.cached_code_hashes.deinit();

        for (self.undo_log.items) |entry| {
            if (entry.prev) |code| self.allocator.free(code);
        }
        self.undo_log.deinit(self.allocator);
        self.checkpoints.deinit(self.allocator);
    }

    pub fn get(self: *ContractCache, address: Address) ?[]const u8 {
        return self.cache.get(address);
    }

    /// Return cached keccak256(code) for `address`, computing and storing it once lazily.
    pub fn getCodeHash(self: *ContractCache, address: Address) ?[32]u8 {
        if (self.cached_code_hashes.get(address)) |h| return h;
        const code = self.cache.get(address) orelse return null;
        const h = if (code.len == 0) primitives.State.EMPTY_CODE_HASH else Hash.keccak256(code);
        self.cached_code_hashes.put(address, h) catch {};
        return h;
    }

    pub fn put(self: *ContractCache, address: Address, code: []const u8) !void {
        const journaling = self.checkpoints.items.len > 0;
        if (journaling) {
            try self.undo_log.ensureUnusedCapacity(self.allocator, 1);
        }
        const code_copy = try self.allocator.dupe(u8, code);
        errdefer self.allocator.free(code_copy);

        const gop = try self.cache.getOrPut(address);
        _ = self.cached_code_hashes.remove(address);
        if (gop.found_existing) {
            const old_code = gop.value_ptr.*;
            gop.value_ptr.* = code_copy;
            if (journaling) {
                self.undo_log.appendAssumeCapacity(.{ .address = address, .prev = old_code });
            } else {
                self.allocator.free(old_code);
            }
        } else {
            gop.value_ptr.* = code_copy;
            if (journaling) {
                self.undo_log.appendAssumeCapacity(.{ .address = address, .prev = null });
            }
        }
    }

    pub fn has(self: *ContractCache, address: Address) bool {
        return self.cache.contains(address);
    }

    /// Reserve undo space so the next `deleteAssumeCapacity` cannot fail.
    pub fn ensureDeleteCapacity(self: *ContractCache) !void {
        if (self.checkpoints.items.len > 0) try self.undo_log.ensureUnusedCapacity(self.allocator, 1);
    }

    /// Atomic: on `error.OutOfMemory` the cache is unchanged.
    pub fn delete(self: *ContractCache, address: Address) !bool {
        if (!self.cache.contains(address)) return false;
        try self.ensureDeleteCapacity();
        return self.deleteAssumeCapacity(address);
    }

    /// `delete` for callers that already called `ensureDeleteCapacity`.
    pub fn deleteAssumeCapacity(self: *ContractCache, address: Address) bool {
        _ = self.cached_code_hashes.remove(address);
        if (self.checkpoints.items.len > 0) {
            const entry = self.cache.fetchRemove(address) orelse return false;
            self.undo_log.appendAssumeCapacity(.{ .address = address, .prev = entry.value });
            return true;
        }
        if (self.cache.fetchRemove(address)) |entry| {
            self.allocator.free(entry.value);
            return true;
        }
        return false;
    }

    /// Reserve undo space so the next `clearAssumeCapacity` cannot fail.
    pub fn ensureClearCapacity(self: *ContractCache) !void {
        if (self.checkpoints.items.len > 0) try self.undo_log.ensureUnusedCapacity(self.allocator, self.cache.count());
    }

    /// Remove every entry, preserving undo history when checkpointed.
    /// Atomic: on `error.OutOfMemory` the cache is unchanged.
    pub fn clear(self: *ContractCache) !void {
        try self.ensureClearCapacity();
        self.clearAssumeCapacity();
    }

    /// `clear` for callers that already called `ensureClearCapacity`, or that
    /// hold no open checkpoint.
    pub fn clearAssumeCapacity(self: *ContractCache) void {
        self.cached_code_hashes.clearRetainingCapacity();
        if (self.checkpoints.items.len > 0) {
            var it = self.cache.iterator();
            while (it.next()) |entry| {
                self.undo_log.appendAssumeCapacity(.{ .address = entry.key_ptr.*, .prev = entry.value_ptr.* });
            }
            self.cache.clearRetainingCapacity();
            return;
        }
        var it = self.cache.valueIterator();
        while (it.next()) |code| {
            self.allocator.free(code.*);
        }
        self.cache.clearRetainingCapacity();
    }

    pub fn checkpoint(self: *ContractCache) !void {
        try self.checkpoints.append(self.allocator, self.undo_log.items.len);
    }

    pub fn revert(self: *ContractCache) void {
        const mark = self.checkpoints.pop() orelse return;
        while (self.undo_log.items.len > mark) {
            const entry = self.undo_log.pop().?;
            _ = self.cached_code_hashes.remove(entry.address);
            if (entry.prev) |prev| {
                const gop = self.cache.getOrPutAssumeCapacity(entry.address);
                if (gop.found_existing) {
                    self.allocator.free(gop.value_ptr.*);
                }
                gop.value_ptr.* = prev;
            } else if (self.cache.fetchRemove(entry.address)) |removed| {
                self.allocator.free(removed.value);
            }
        }
    }

    pub fn commit(self: *ContractCache) void {
        _ = self.checkpoints.pop() orelse return;
        if (self.checkpoints.items.len == 0) {
            for (self.undo_log.items) |entry| {
                if (entry.prev) |code| self.allocator.free(code);
            }
            self.undo_log.clearRetainingCapacity();
        }
    }

    /// Retire the oldest (bottom) checkpoint and free any undo-log bytecode
    /// buffers that precede the new oldest checkpoint.
    pub fn retireOldestCheckpoint(self: *ContractCache) void {
        if (self.checkpoints.items.len == 0) return;
        _ = self.checkpoints.orderedRemove(0);
        if (self.checkpoints.items.len == 0) {
            for (self.undo_log.items) |entry| {
                if (entry.prev) |code| self.allocator.free(code);
            }
            self.undo_log.clearRetainingCapacity();
            return;
        }
        const new_base = self.checkpoints.items[0];
        if (new_base > 0) {
            for (self.undo_log.items[0..new_base]) |entry| {
                if (entry.prev) |code| self.allocator.free(code);
            }
            const remaining = self.undo_log.items.len - new_base;
            std.mem.copyForwards(UndoEntry, self.undo_log.items[0..remaining], self.undo_log.items[new_base..]);
            self.undo_log.items.len = remaining;
            for (self.checkpoints.items) |*cp| {
                cp.* -= new_base;
            }
        }
    }

    pub fn count(self: *ContractCache) usize {
        return self.cache.count();
    }
};

/// Checkpointed set of accounts whose storage has been cleared locally
/// (so fork-mode reads return 0 instead of falling through to the remote backend).
pub const ClearedStorageCache = struct {
    const UndoEntry = struct {
        address: Address,
        prev: bool,
    };

    allocator: std.mem.Allocator,
    map: std.AutoHashMap(Address, void),
    checkpoints: std.ArrayList(usize),
    undo_log: std.ArrayList(UndoEntry),

    pub fn init(allocator: std.mem.Allocator) !ClearedStorageCache {
        return .{
            .allocator = allocator,
            .map = std.AutoHashMap(Address, void).init(allocator),
            .checkpoints = .empty,
            .undo_log = .empty,
        };
    }

    pub fn deinit(self: *ClearedStorageCache) void {
        self.map.deinit();
        self.checkpoints.deinit(self.allocator);
        self.undo_log.deinit(self.allocator);
    }

    pub fn contains(self: *const ClearedStorageCache, address: Address) bool {
        return self.map.contains(address);
    }

    /// Reserve capacity for a subsequent `markAssumeCapacity` call so callers
    /// can combine storage clearing with cleared-set updates atomically.
    pub fn ensureMarkCapacity(self: *ClearedStorageCache) !void {
        try self.map.ensureUnusedCapacity(1);
        if (self.checkpoints.items.len > 0) {
            try self.undo_log.ensureUnusedCapacity(self.allocator, 1);
        }
    }

    /// Mark `address` as having cleared storage using pre-reserved capacity.
    pub fn markAssumeCapacity(self: *ClearedStorageCache, address: Address) void {
        const gop = self.map.getOrPutAssumeCapacity(address);
        if (!gop.found_existing) {
            gop.value_ptr.* = {};
            if (self.checkpoints.items.len > 0) {
                self.undo_log.appendAssumeCapacity(.{ .address = address, .prev = false });
            }
        }
    }

    pub fn mark(self: *ClearedStorageCache, address: Address) !void {
        if (self.map.contains(address)) return;
        try self.ensureMarkCapacity();
        self.markAssumeCapacity(address);
    }

    /// Reserve undo space so the next `clearAssumeCapacity` cannot fail.
    pub fn ensureClearCapacity(self: *ClearedStorageCache) !void {
        if (self.checkpoints.items.len > 0) try self.undo_log.ensureUnusedCapacity(self.allocator, self.map.count());
    }

    /// Remove every entry, preserving undo history when checkpointed.
    /// Atomic: on `error.OutOfMemory` the cache is unchanged.
    pub fn clear(self: *ClearedStorageCache) !void {
        try self.ensureClearCapacity();
        self.clearAssumeCapacity();
    }

    /// `clear` for callers that already called `ensureClearCapacity`, or that
    /// hold no open checkpoint.
    pub fn clearAssumeCapacity(self: *ClearedStorageCache) void {
        if (self.checkpoints.items.len > 0) {
            var it = self.map.keyIterator();
            while (it.next()) |key| {
                self.undo_log.appendAssumeCapacity(.{ .address = key.*, .prev = true });
            }
        }
        self.map.clearRetainingCapacity();
    }

    pub fn checkpoint(self: *ClearedStorageCache) !void {
        try self.checkpoints.append(self.allocator, self.undo_log.items.len);
    }

    pub fn revert(self: *ClearedStorageCache) void {
        const mark_idx = self.checkpoints.pop() orelse return;
        while (self.undo_log.items.len > mark_idx) {
            const entry = self.undo_log.pop().?;
            if (entry.prev) {
                self.map.putAssumeCapacity(entry.address, {});
            } else {
                _ = self.map.remove(entry.address);
            }
        }
    }

    pub fn commit(self: *ClearedStorageCache) void {
        _ = self.checkpoints.pop() orelse return;
        if (self.checkpoints.items.len == 0) {
            self.undo_log.clearRetainingCapacity();
        }
    }

    /// Retire the oldest (bottom) checkpoint and discard any undo-log entries
    /// that precede the new oldest checkpoint.
    pub fn retireOldestCheckpoint(self: *ClearedStorageCache) void {
        if (self.checkpoints.items.len == 0) return;
        _ = self.checkpoints.orderedRemove(0);
        if (self.checkpoints.items.len == 0) {
            self.undo_log.clearRetainingCapacity();
            return;
        }
        const new_base = self.checkpoints.items[0];
        if (new_base > 0) {
            const remaining = self.undo_log.items.len - new_base;
            std.mem.copyForwards(UndoEntry, self.undo_log.items[0..remaining], self.undo_log.items[new_base..]);
            self.undo_log.items.len = remaining;
            for (self.checkpoints.items) |*cp| {
                cp.* -= new_base;
            }
        }
    }

    pub fn count(self: *const ClearedStorageCache) usize {
        return self.map.count();
    }
};

// Tests
test "AccountCache - basic operations" {
    const allocator = std.testing.allocator;
    var cache = try AccountCache.init(allocator);
    defer cache.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const account = AccountState{
        .nonce = 5,
        .balance = 1000,
        .code_hash = Hash.ZERO,
        .storage_root = Hash.ZERO,
    };

    try cache.put(addr, account);
    try std.testing.expect(cache.has(addr));

    const retrieved = cache.get(addr).?;
    try std.testing.expectEqual(@as(u64, 5), retrieved.nonce);
    try std.testing.expectEqual(@as(u256, 1000), retrieved.balance);
}

test "AccountCache - checkpoint and revert" {
    const allocator = std.testing.allocator;
    var cache = try AccountCache.init(allocator);
    defer cache.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const account1 = AccountState{ .nonce = 5, .balance = 1000, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO };

    try cache.put(addr, account1);
    try cache.checkpoint();

    // Modify after checkpoint
    const account2 = AccountState{ .nonce = 10, .balance = 2000, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO };
    try cache.put(addr, account2);

    const modified = cache.get(addr).?;
    try std.testing.expectEqual(@as(u64, 10), modified.nonce);

    // Revert
    cache.revert();

    const reverted = cache.get(addr).?;
    try std.testing.expectEqual(@as(u64, 5), reverted.nonce);
    try std.testing.expectEqual(@as(u256, 1000), reverted.balance);
}

test "AccountCache - checkpoint and commit" {
    const allocator = std.testing.allocator;
    var cache = try AccountCache.init(allocator);
    defer cache.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const account1 = AccountState{ .nonce = 5, .balance = 1000, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO };

    try cache.put(addr, account1);
    try cache.checkpoint();

    // Modify
    const account2 = AccountState{ .nonce = 10, .balance = 2000, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO };
    try cache.put(addr, account2);

    // Commit
    cache.commit();

    // Changes should persist
    const committed = cache.get(addr).?;
    try std.testing.expectEqual(@as(u64, 10), committed.nonce);
    try std.testing.expectEqual(@as(u256, 2000), committed.balance);
}

test "StorageCache - basic operations" {
    const allocator = std.testing.allocator;
    var cache = try StorageCache.init(allocator);
    defer cache.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const slot: u256 = 42;
    const value: u256 = 9999;

    try cache.put(addr, slot, value);
    try std.testing.expect(cache.has(addr, slot));

    const retrieved = cache.get(addr, slot).?;
    try std.testing.expectEqual(value, retrieved);
}

test "StorageCache - checkpoint and revert" {
    const allocator = std.testing.allocator;
    var cache = try StorageCache.init(allocator);
    defer cache.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const slot: u256 = 42;

    try cache.put(addr, slot, 100);
    try cache.checkpoint();

    // Modify
    try cache.put(addr, slot, 200);
    try std.testing.expectEqual(@as(u256, 200), cache.get(addr, slot).?);

    // Revert
    cache.revert();
    try std.testing.expectEqual(@as(u256, 100), cache.get(addr, slot).?);
}

test "ContractCache - basic operations" {
    const allocator = std.testing.allocator;
    var cache = try ContractCache.init(allocator);
    defer cache.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const code = [_]u8{ 0x60, 0x60, 0x60, 0x40 };

    try cache.put(addr, &code);
    try std.testing.expect(cache.has(addr));

    const retrieved = cache.get(addr).?;
    try std.testing.expectEqualSlices(u8, &code, retrieved);
}

test "ContractCache - checkpoint and revert" {
    const allocator = std.testing.allocator;
    var cache = try ContractCache.init(allocator);
    defer cache.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const code1 = [_]u8{ 0x60, 0x60 };
    const code2 = [_]u8{ 0x60, 0x60, 0x60, 0x40 };

    try cache.put(addr, &code1);
    try cache.checkpoint();

    // Modify
    try cache.put(addr, &code2);
    try std.testing.expectEqualSlices(u8, &code2, cache.get(addr).?);

    // Revert
    cache.revert();
    try std.testing.expectEqualSlices(u8, &code1, cache.get(addr).?);
}

test "AccountCache - retireOldestCheckpoint bounds undo_log and preserves remaining reverts" {
    const allocator = std.testing.allocator;
    var cache = try AccountCache.init(allocator);
    defer cache.deinit();

    // No-op when empty
    cache.retireOldestCheckpoint();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const addr2 = Address{ .bytes = [_]u8{0x22} ++ @as([19]u8, @splat(0)) };

    try cache.put(addr, .{ .nonce = 1, .balance = 100, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO });

    // CP 0
    try cache.checkpoint();
    try cache.put(addr, .{ .nonce = 2, .balance = 200, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO });
    try cache.put(addr2, .{ .nonce = 10, .balance = 1000, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO });

    // CP 1
    try cache.checkpoint();
    try cache.put(addr, .{ .nonce = 3, .balance = 300, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO });
    _ = try cache.delete(addr2);

    // CP 2
    try cache.checkpoint();
    try cache.put(addr, .{ .nonce = 4, .balance = 400, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO });

    try std.testing.expectEqual(@as(usize, 5), cache.undo_log.items.len);

    // Retire CP 0 -> drops the 2 undo entries before CP 1
    cache.retireOldestCheckpoint();
    try std.testing.expectEqual(@as(usize, 2), cache.checkpoints.items.len);
    try std.testing.expectEqual(@as(usize, 0), cache.checkpoints.items[0]);
    try std.testing.expectEqual(@as(usize, 2), cache.checkpoints.items[1]);
    try std.testing.expectEqual(@as(usize, 3), cache.undo_log.items.len);

    // Revert CP 2 -> back to CP 2 state (nonce=3, addr2 deleted)
    cache.revert();
    try std.testing.expectEqual(@as(u64, 3), cache.get(addr).?.nonce);
    try std.testing.expect(!cache.has(addr2));

    // Revert CP 1 -> back to CP 1 state (nonce=2, addr2 present)
    cache.revert();
    try std.testing.expectEqual(@as(u64, 2), cache.get(addr).?.nonce);
    try std.testing.expectEqual(@as(u64, 10), cache.get(addr2).?.nonce);
    try std.testing.expectEqual(@as(usize, 0), cache.undo_log.items.len);

    // Single checkpoint retirement clears undo_log completely
    try cache.checkpoint();
    try cache.put(addr, .{ .nonce = 99, .balance = 999, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO });
    try std.testing.expectEqual(@as(usize, 1), cache.undo_log.items.len);
    cache.retireOldestCheckpoint();
    try std.testing.expectEqual(@as(usize, 0), cache.checkpoints.items.len);
    try std.testing.expectEqual(@as(usize, 0), cache.undo_log.items.len);
    try std.testing.expectEqual(@as(u64, 99), cache.get(addr).?.nonce);
}

test "StorageCache - retireOldestCheckpoint frees removed_account maps and preserves reverts" {
    const allocator = std.testing.allocator;
    var cache = try StorageCache.init(allocator);
    defer cache.deinit();

    const addr1 = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const addr2 = Address{ .bytes = [_]u8{0x22} ++ @as([19]u8, @splat(0)) };

    try cache.put(addr1, 1, 100);
    try cache.put(addr2, 2, 200);

    // CP 0: deleteAccount creates a removed_account entry with owned HashMap
    try cache.checkpoint();
    try cache.deleteAccount(addr1);
    try cache.put(addr2, 2, 201);

    // CP 1: clear creates another removed_account entry
    try cache.checkpoint();
    try cache.clear();
    try cache.put(addr1, 5, 555);

    // CP 2
    try cache.checkpoint();
    try cache.put(addr1, 5, 666);

    // Retire CP 0 -> frees addr1's removed_account map cleanly (verified by testing.allocator)
    cache.retireOldestCheckpoint();
    try std.testing.expectEqual(@as(usize, 2), cache.checkpoints.items.len);
    try std.testing.expectEqual(@as(usize, 0), cache.checkpoints.items[0]);

    // Revert CP 2 -> back to slot 5 = 555
    cache.revert();
    try std.testing.expectEqual(@as(u256, 555), cache.get(addr1, 5).?);
    try std.testing.expect(cache.get(addr2, 2) == null);

    // Revert CP 1 -> back to addr1 deleted, addr2 slot 2 = 201
    cache.revert();
    try std.testing.expect(cache.get(addr1, 1) == null);
    try std.testing.expect(cache.get(addr1, 5) == null);
    try std.testing.expectEqual(@as(u256, 201), cache.get(addr2, 2).?);
}

test "ContractCache - retireOldestCheckpoint frees retired bytecode slices without leaks" {
    const allocator = std.testing.allocator;
    var cache = try ContractCache.init(allocator);
    defer cache.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const code1 = [_]u8{ 0x60, 0x01 };
    const code2 = [_]u8{ 0x60, 0x02, 0x03 };
    const code3 = [_]u8{ 0x60, 0x04, 0x05, 0x06 };

    try cache.put(addr, &code1);

    // CP 0: overwrite code1 -> code2 (code1 owned by undo_log[0])
    try cache.checkpoint();
    try cache.put(addr, &code2);

    // CP 1: overwrite code2 -> code3 (code2 owned by undo_log[1])
    try cache.checkpoint();
    try cache.put(addr, &code3);

    // Retire CP 0 -> frees code1, shifts code2 entry to index 0
    cache.retireOldestCheckpoint();
    try std.testing.expectEqual(@as(usize, 1), cache.checkpoints.items.len);
    try std.testing.expectEqual(@as(usize, 0), cache.checkpoints.items[0]);
    try std.testing.expectEqual(@as(usize, 1), cache.undo_log.items.len);

    // Revert CP 1 -> restores code2 and frees code3
    cache.revert();
    try std.testing.expectEqualSlices(u8, &code2, cache.get(addr).?);
    try std.testing.expectEqual(@as(usize, 0), cache.undo_log.items.len);
}

test "ClearedStorageCache - checkpoint, revert, commit, clear, and retireOldestCheckpoint" {
    const allocator = std.testing.allocator;
    var cache = try ClearedStorageCache.init(allocator);
    defer cache.deinit();

    const addr1 = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const addr2 = Address{ .bytes = [_]u8{0x22} ++ @as([19]u8, @splat(0)) };

    try cache.mark(addr1);
    try std.testing.expect(cache.contains(addr1));
    try std.testing.expect(!cache.contains(addr2));

    // CP 0
    try cache.checkpoint();
    try cache.mark(addr2);
    try std.testing.expect(cache.contains(addr2));

    // CP 1
    try cache.checkpoint();
    try cache.clear();
    try std.testing.expect(!cache.contains(addr1));
    try std.testing.expect(!cache.contains(addr2));

    // Retire CP 0 -> addr2 stays committed in base, CP 1 still reverts clear()
    cache.retireOldestCheckpoint();
    try std.testing.expectEqual(@as(usize, 1), cache.checkpoints.items.len);
    cache.revert();
    try std.testing.expect(cache.contains(addr1));
    try std.testing.expect(cache.contains(addr2));
}

test "StateCache - revert allocates nothing under zero-budget FailingAllocator" {
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{});
    const allocator = failing.allocator();

    var accounts = try AccountCache.init(allocator);
    defer accounts.deinit();
    var storage = try StorageCache.init(allocator);
    defer storage.deinit();
    var contracts = try ContractCache.init(allocator);
    defer contracts.deinit();
    var cleared = try ClearedStorageCache.init(allocator);
    defer cleared.deinit();

    const addr1 = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const addr2 = Address{ .bytes = [_]u8{0x22} ++ @as([19]u8, @splat(0)) };
    const addr3 = Address{ .bytes = [_]u8{0x33} ++ @as([19]u8, @splat(0)) };

    try accounts.put(addr1, .{ .nonce = 1, .balance = 100, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO });
    try accounts.put(addr2, .{ .nonce = 2, .balance = 200, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO });
    try storage.put(addr1, 1, 11);
    try storage.put(addr1, 2, 22);
    try storage.put(addr2, 3, 33);
    try contracts.put(addr1, &.{ 0x60, 0x01 });
    try contracts.put(addr2, &.{ 0x60, 0x02 });
    try cleared.mark(addr1);

    try accounts.checkpoint();
    try storage.checkpoint();
    try contracts.checkpoint();
    try cleared.checkpoint();

    // Mix puts, deletes, zeroAccountStorage, deleteAccount, and clear
    _ = try accounts.delete(addr1);
    try accounts.put(addr3, .{ .nonce = 3, .balance = 300, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO });
    try accounts.clear();
    try accounts.put(addr2, .{ .nonce = 99, .balance = 999, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO });

    _ = try storage.delete(addr1, 1);
    try storage.zeroAccountStorage(addr1);
    try storage.deleteAccount(addr2);
    try storage.put(addr3, 9, 99);
    try storage.clear();
    try storage.put(addr1, 1, 777);

    _ = try contracts.delete(addr1);
    try contracts.put(addr3, &.{ 0x60, 0x03 });
    try contracts.clear();
    try contracts.put(addr2, &.{0xfe});

    try cleared.mark(addr2);
    try cleared.clear();
    try cleared.mark(addr3);

    // Deny all further allocations: revert must succeed without allocating or panicking
    failing.fail_index = failing.alloc_index;
    accounts.revert();
    storage.revert();
    contracts.revert();
    cleared.revert();
    failing.fail_index = std.math.maxInt(usize);

    try std.testing.expectEqual(@as(u64, 1), accounts.get(addr1).?.nonce);
    try std.testing.expectEqual(@as(u64, 2), accounts.get(addr2).?.nonce);
    try std.testing.expect(!accounts.has(addr3));
    try std.testing.expectEqual(@as(u256, 11), storage.get(addr1, 1).?);
    try std.testing.expectEqual(@as(u256, 22), storage.get(addr1, 2).?);
    try std.testing.expectEqual(@as(u256, 33), storage.get(addr2, 3).?);
    try std.testing.expect(storage.get(addr3, 9) == null);
    try std.testing.expectEqualSlices(u8, &.{ 0x60, 0x01 }, contracts.get(addr1).?);
    try std.testing.expectEqualSlices(u8, &.{ 0x60, 0x02 }, contracts.get(addr2).?);
    try std.testing.expect(!contracts.has(addr3));
    try std.testing.expect(cleared.contains(addr1));
    try std.testing.expect(!cleared.contains(addr2));
    try std.testing.expect(!cleared.contains(addr3));
}

fn contractCacheOverwriteOom(allocator: std.mem.Allocator) !void {
    var cache = try ContractCache.init(allocator);
    defer cache.deinit();

    const addr = Address{ .bytes = [_]u8{0x22} ++ @as([19]u8, @splat(0)) };
    try cache.put(addr, &[_]u8{ 0x60, 0x01 });
    try cache.put(addr, &[_]u8{ 0x60, 0x02, 0x60, 0x03 });
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0x60, 0x02, 0x60, 0x03 }, cache.get(addr).?);
}

test "ContractCache - overwrite does not UAF or leak on OutOfMemory" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, contractCacheOverwriteOom, .{});
}

test "StateCache - deletes and clears under OOM change nothing, then succeed and revert" {
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{});
    const allocator = failing.allocator();
    var accounts = try AccountCache.init(allocator);
    defer accounts.deinit();
    var storage = try StorageCache.init(allocator);
    defer storage.deinit();
    var contracts = try ContractCache.init(allocator);
    defer contracts.deinit();
    var cleared = try ClearedStorageCache.init(allocator);
    defer cleared.deinit();

    const a = Address{ .bytes = @splat(1) };
    const b = Address{ .bytes = @splat(2) };
    const absent = Address{ .bytes = @splat(3) };
    const root: [32]u8 = @splat(0xaa);
    for ([_]Address{ a, b }) |address| {
        try accounts.put(address, .{ .nonce = 7, .balance = 9, .code_hash = Hash.ZERO, .storage_root = Hash.ZERO });
        try contracts.put(address, &.{0xfe});
        try cleared.mark(address);
        for (0..20) |slot| try storage.put(address, slot, slot + 1);
        storage.setCachedRoot(address, root);
    }
    // The undo logs stay empty here, so every journaled removal must allocate.
    try accounts.checkpoint();
    try storage.checkpoint();
    try contracts.checkpoint();
    try cleared.checkpoint();

    failing.fail_index = failing.alloc_index;
    failing.resize_fail_index = failing.resize_index;
    try std.testing.expectError(error.OutOfMemory, accounts.delete(a));
    try std.testing.expectError(error.OutOfMemory, accounts.clear());
    try std.testing.expectError(error.OutOfMemory, storage.delete(a, 3));
    try std.testing.expectError(error.OutOfMemory, storage.deleteAccount(a));
    try std.testing.expectError(error.OutOfMemory, storage.clear());
    try std.testing.expectError(error.OutOfMemory, contracts.delete(a));
    try std.testing.expectError(error.OutOfMemory, contracts.clear());
    try std.testing.expectError(error.OutOfMemory, cleared.clear());
    // Removing something that is not there needs no undo entry.
    try std.testing.expect(!try accounts.delete(absent));
    try std.testing.expect(!try storage.delete(a, 99));
    try storage.deleteAccount(absent);
    try std.testing.expect(!try contracts.delete(absent));

    try expectRemovalFixture(&accounts, &storage, &contracts, &cleared, &.{ a, b });
    for ([_]Address{ a, b }) |address| {
        try std.testing.expectEqual(@as(?[32]u8, root), storage.getCachedRoot(address));
    }
    try std.testing.expectEqual(@as(usize, 0), accounts.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), storage.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), contracts.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), cleared.undo_log.items.len);

    failing.fail_index = std.math.maxInt(usize);
    failing.resize_fail_index = std.math.maxInt(usize);
    try std.testing.expect(try accounts.delete(a));
    try std.testing.expect(try storage.delete(a, 3));
    try storage.deleteAccount(b);
    try std.testing.expect(try contracts.delete(a));
    try accounts.clear();
    try storage.clear();
    try contracts.clear();
    try cleared.clear();
    try std.testing.expectEqual(@as(usize, 0), accounts.count() + storage.count() + contracts.count() + cleared.count());

    accounts.revert();
    storage.revert();
    contracts.revert();
    cleared.revert();
    try expectRemovalFixture(&accounts, &storage, &contracts, &cleared, &.{ a, b });
}

fn expectRemovalFixture(
    accounts: *AccountCache,
    storage: *StorageCache,
    contracts: *ContractCache,
    cleared: *ClearedStorageCache,
    addresses: []const Address,
) !void {
    try std.testing.expectEqual(addresses.len, accounts.count());
    try std.testing.expectEqual(addresses.len * 20, storage.count());
    try std.testing.expectEqual(addresses.len, contracts.count());
    try std.testing.expectEqual(addresses.len, cleared.count());
    for (addresses) |address| {
        try std.testing.expectEqual(@as(u64, 7), accounts.get(address).?.nonce);
        try std.testing.expectEqualSlices(u8, &.{0xfe}, contracts.get(address).?);
        try std.testing.expect(cleared.contains(address));
        for (0..20) |slot| try std.testing.expectEqual(@as(?u256, slot + 1), storage.get(address, slot));
    }
}
