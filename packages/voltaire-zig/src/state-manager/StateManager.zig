//! StateManager - Main state manager with snapshot support
//!
//! Wraps JournaledState and provides:
//! - Convenience methods for state access (getBalance, setNonce, etc.)
//! - Snapshot tracking for testing (snapshot/revertToSnapshot)
//! - Checkpoint operations
//!
//! ## Snapshot vs Checkpoint
//! - Checkpoint: Low-level journaling (push state to stack)
//! - Snapshot: High-level testing feature (returns snapshot ID for later revert)
//!
//! ## Usage
//! ```zig
//! const StateManager = @import("state-manager").StateManager;
//!
//! var manager = try StateManager.init(allocator, fork_backend);
//! defer manager.deinit();
//!
//! // State access
//! const balance = try manager.getBalance(address);
//! try manager.setBalance(address, 1000);
//!
//! // Checkpoint operations
//! try manager.checkpoint();
//! manager.revert(); // or manager.commit()
//!
//! // Snapshot operations (for testing)
//! const snap_id = try manager.snapshot();
//! try manager.setBalance(address, 2000);
//! try manager.revertToSnapshot(snap_id); // Restores balance to previous value
//! ```

const std = @import("std");
const primitives = @import("primitives");
const Address = primitives.Address;
const JournaledState = @import("JournaledState.zig");
const StateCache = @import("StateCache.zig");
const ForkBackend = @import("ForkBackend.zig");
const StateBackendMod = @import("StateBackend.zig");
const StateBackend = StateBackendMod.StateBackend;
const AccountPresence = StateBackendMod.AccountPresence;

/// A live named snapshot: its ID and the checkpoint depth recorded just
/// before its checkpoint was pushed. The snapshot's own checkpoint sits at
/// index `depth` of the checkpoint stack, so the snapshot is live only while
/// the checkpoint depth is greater than `depth`.
const Snapshot = struct {
    id: u64,
    depth: usize,
};

/// Main state manager with snapshot support
pub const StateManager = struct {
    allocator: std.mem.Allocator,
    journaled_state: JournaledState.JournaledState,
    snapshot_counter: u64,
    /// Live snapshots, oldest first. Both `id` and `depth` strictly increase
    /// toward the top, mirroring the checkpoint stack.
    snapshots: std.ArrayList(Snapshot),

    pub fn init(
        allocator: std.mem.Allocator,
        fork_backend: ?*ForkBackend.ForkBackend,
    ) !StateManager {
        return .{
            .allocator = allocator,
            .journaled_state = try JournaledState.JournaledState.init(allocator, fork_backend),
            .snapshot_counter = 0,
            .snapshots = .empty,
        };
    }

    pub fn deinit(self: *StateManager) void {
        self.journaled_state.deinit();
        self.snapshots.deinit(self.allocator);
    }

    // State accessors
    pub fn getBalance(self: *StateManager, address: Address) !u256 {
        const account = try self.journaled_state.getAccount(address);
        return account.balance;
    }

    pub fn getNonce(self: *StateManager, address: Address) !u64 {
        const account = try self.journaled_state.getAccount(address);
        return account.nonce;
    }

    pub fn getCode(self: *StateManager, address: Address) ![]const u8 {
        return try self.journaled_state.getCode(address);
    }

    pub fn getStorage(self: *StateManager, address: Address, slot: u256) !u256 {
        return try self.journaled_state.getStorage(address, slot);
    }

    // Read-only state accessors (never pollute normal overlay caches on fork reads)
    pub fn getAccountReadOnly(self: *StateManager, address: Address) !StateCache.AccountState {
        return try self.journaled_state.getAccountReadOnly(address);
    }

    pub fn getBalanceReadOnly(self: *StateManager, address: Address) !u256 {
        const account = try self.journaled_state.getAccountReadOnly(address);
        return account.balance;
    }

    pub fn getNonceReadOnly(self: *StateManager, address: Address) !u64 {
        const account = try self.journaled_state.getAccountReadOnly(address);
        return account.nonce;
    }

    pub fn getCodeReadOnly(self: *StateManager, address: Address) ![]const u8 {
        return try self.journaled_state.getCodeReadOnly(address);
    }

    pub fn getStorageReadOnly(self: *StateManager, address: Address, slot: u256) !u256 {
        return try self.journaled_state.getStorageReadOnly(address, slot);
    }

    /// Put a fresh account directly into the cache, bypassing fork backend reads.
    /// Use this for seeding dev accounts at init time where the local overlay
    /// should unconditionally override any remote state.
    pub fn initAccount(self: *StateManager, address: Address, balance: u256) !void {
        var account = StateCache.AccountState.init();
        account.balance = balance;
        try self.journaled_state.putAccount(address, account);
    }

    // State mutators
    pub fn setBalance(self: *StateManager, address: Address, balance: u256) !void {
        var account = try self.journaled_state.getAccountReadOnly(address);
        account.balance = balance;
        try self.journaled_state.putAccount(address, account);
    }

    pub fn setNonce(self: *StateManager, address: Address, nonce: u64) !void {
        var account = try self.journaled_state.getAccountReadOnly(address);
        account.nonce = nonce;
        try self.journaled_state.putAccount(address, account);
    }

    pub fn setCode(self: *StateManager, address: Address, code: []const u8) !void {
        try self.journaled_state.putCode(address, code);
    }

    pub fn setStorage(self: *StateManager, address: Address, slot: u256, value: u256) !void {
        try self.journaled_state.putStorage(address, slot, value);
    }

    /// Mark an account's storage as cleared and zero locally cached slots so
    /// fork-mode reads return 0 instead of falling through to remote state.
    pub fn markStorageCleared(self: *StateManager, address: Address) !void {
        try self.journaled_state.markStorageCleared(address);
    }

    /// Return whether `address` has been marked as having cleared storage.
    pub fn isStorageCleared(self: *const StateManager, address: Address) bool {
        return self.journaled_state.isStorageCleared(address);
    }

    // Persistent backend (requires -Dstate-backend=true, the default)

    /// Attach a read-only persistent backend. See `JournaledState.attachBackend`.
    pub fn attachBackend(self: *StateManager, backend: StateBackend) void {
        self.journaled_state.attachBackend(backend);
    }

    /// Detach the persistent backend. See `JournaledState.detachBackend`.
    pub fn detachBackend(self: *StateManager) void {
        self.journaled_state.detachBackend();
    }

    /// Return whether a persistent backend is attached.
    pub fn hasBackend(self: *const StateManager) bool {
        return self.journaled_state.hasBackend();
    }

    /// Delete an account with a journaled tombstone. See `JournaledState.deleteAccount`.
    pub fn deleteAccount(self: *StateManager, address: Address) !void {
        try self.journaled_state.deleteAccount(address);
    }

    /// Return whether `address` carries a tombstone from `deleteAccount`.
    pub fn isAccountDeleted(self: *const StateManager, address: Address) bool {
        return self.journaled_state.isAccountDeleted(address);
    }

    /// Classify an account as `absent`, `empty`, or `non_empty`.
    /// See `JournaledState.accountPresence`.
    pub fn accountPresence(self: *StateManager, address: Address) !AccountPresence {
        return try self.journaled_state.accountPresence(address);
    }

    /// Return whether `address` has any nonzero storage. See `JournaledState.hasStorage`.
    pub fn hasStorage(self: *StateManager, address: Address) !bool {
        return try self.journaled_state.hasStorage(address);
    }

    // Dirty tracking: what was written, never what was only read from a backend

    pub fn dirtyAccounts(self: *StateManager) std.AutoHashMap(Address, StateCache.AccountState).Iterator {
        return self.journaled_state.dirtyAccounts();
    }

    pub fn dirtyStorage(self: *StateManager) JournaledState.DirtyStorageIterator {
        return self.journaled_state.dirtyStorage();
    }

    pub fn dirtyCode(self: *StateManager) std.AutoHashMap(Address, []const u8).Iterator {
        return self.journaled_state.dirtyCode();
    }

    pub fn clearedStorageAccounts(self: *StateManager) std.AutoHashMap(Address, void).KeyIterator {
        return self.journaled_state.clearedStorageAccounts();
    }

    pub fn deletedAccounts(self: *StateManager) std.AutoHashMap(Address, void).KeyIterator {
        return self.journaled_state.deletedAccounts();
    }

    /// Drop the overlay, backend read caches, every checkpoint, and every
    /// snapshot, keeping `backend` and `fork_backend` attached. Snapshot IDs
    /// issued before the reset become invalid; new IDs keep increasing.
    pub fn resetOverlay(self: *StateManager) void {
        self.journaled_state.resetOverlay();
        self.snapshots.clearRetainingCapacity();
    }

    // Checkpoint operations
    pub fn checkpoint(self: *StateManager) !void {
        try self.journaled_state.checkpoint();
    }

    /// Pop the top checkpoint and restore its state. A snapshot whose
    /// checkpoint is popped here is consumed and can no longer be reverted to.
    pub fn revert(self: *StateManager) void {
        self.journaled_state.revert();
        self.dropConsumedSnapshots();
    }

    /// Pop the top checkpoint and keep current state. A snapshot whose
    /// checkpoint is popped here is consumed and can no longer be reverted to.
    pub fn commit(self: *StateManager) void {
        self.journaled_state.commit();
        self.dropConsumedSnapshots();
    }

    // Snapshot operations

    /// Push a checkpoint and return an ID that `revertToSnapshot` accepts.
    ///
    /// Atomic: on `error.OutOfMemory` the state, the checkpoint depth, and
    /// the next snapshot ID are unchanged.
    pub fn snapshot(self: *StateManager) !u64 {
        // Reserve the bookkeeping slot first so nothing can fail after the
        // checkpoint is pushed. `JournaledState.checkpoint` is itself atomic.
        try self.snapshots.ensureUnusedCapacity(self.allocator, 1);

        const depth = self.getCheckpointDepth();
        try self.journaled_state.checkpoint();

        const snapshot_id = self.snapshot_counter;
        self.snapshots.appendAssumeCapacity(.{ .id = snapshot_id, .depth = depth });
        self.snapshot_counter += 1;

        return snapshot_id;
    }

    /// Restore the state captured by `snapshot_id`, then discard that
    /// snapshot and every newer one.
    ///
    /// Returns `error.InvalidSnapshot`, leaving state untouched, if the ID
    /// is unknown, was already reverted to, or had its checkpoint popped by
    /// a raw `revert()`/`commit()`. Allocates nothing.
    pub fn revertToSnapshot(self: *StateManager, snapshot_id: u64) !void {
        var index = self.snapshots.items.len;
        while (index > 0) {
            index -= 1;
            if (self.snapshots.items[index].id == snapshot_id) break;
        } else return error.InvalidSnapshot;

        const target_depth = self.snapshots.items[index].depth;

        // `dropConsumedSnapshots` keeps every live snapshot's checkpoint on
        // the stack; fail closed if that ever stops holding.
        if (self.getCheckpointDepth() <= target_depth) return error.InvalidSnapshot;

        // Revert until we reach target depth
        while (self.getCheckpointDepth() > target_depth) {
            self.journaled_state.revert();
        }

        // Remove this snapshot and all newer ones
        self.snapshots.shrinkRetainingCapacity(index);
    }

    /// Retire the oldest snapshot if it matches `snapshot_id` and sits at the
    /// bottom of the checkpoint stack (`depth == 0`), discarding any undo-log
    /// entries that are no longer reachable by remaining snapshots.
    /// Returns `true` if retired, `false` otherwise.
    pub fn retireOldestSnapshot(self: *StateManager, snapshot_id: u64) bool {
        if (self.snapshots.items.len == 0 or self.getCheckpointDepth() == 0) return false;
        const oldest = self.snapshots.items[0];
        if (oldest.id != snapshot_id or oldest.depth != 0) return false;

        self.journaled_state.retireOldestCheckpoint();
        _ = self.snapshots.orderedRemove(0);
        for (self.snapshots.items) |*entry| {
            entry.depth -= 1;
        }
        return true;
    }

    /// Drop every snapshot whose checkpoint is no longer on the stack.
    fn dropConsumedSnapshots(self: *StateManager) void {
        const depth = self.getCheckpointDepth();
        var len = self.snapshots.items.len;
        while (len > 0 and self.snapshots.items[len - 1].depth >= depth) len -= 1;
        self.snapshots.shrinkRetainingCapacity(len);
    }

    fn getCheckpointDepth(self: *StateManager) usize {
        // Assuming all caches have same depth (they're synced)
        return self.journaled_state.account_cache.checkpoints.items.len;
    }

    // Cache management
    /// Clear all caches. See `JournaledState.clearCaches`.
    pub fn clearCaches(self: *StateManager) !void {
        try self.journaled_state.clearCaches();
    }

    pub fn clearForkCache(self: *StateManager) void {
        if (self.journaled_state.fork_backend) |fork| {
            fork.clearCaches();
        }
    }

    pub fn accountIterator(self: *StateManager) std.AutoHashMap(Address, StateCache.AccountState).Iterator {
        return self.journaled_state.account_cache.iterator();
    }
};

// Tests
test "StateManager - basic state operations" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };

    // Set and get balance
    try manager.setBalance(addr, 1000);
    const balance = try manager.getBalance(addr);
    try std.testing.expectEqual(@as(u256, 1000), balance);

    // Set and get nonce
    try manager.setNonce(addr, 5);
    const nonce = try manager.getNonce(addr);
    try std.testing.expectEqual(@as(u64, 5), nonce);

    // Set and get storage
    try manager.setStorage(addr, 42, 9999);
    const value = try manager.getStorage(addr, 42);
    try std.testing.expectEqual(@as(u256, 9999), value);

    // Set and get code
    const code = [_]u8{ 0x60, 0x60, 0x60, 0x40 };
    try manager.setCode(addr, &code);
    const retrieved_code = try manager.getCode(addr);
    try std.testing.expectEqualSlices(u8, &code, retrieved_code);
}

test "StateManager - checkpoint operations" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };

    // Initial state
    try manager.setBalance(addr, 1000);
    try manager.checkpoint();

    // Modify
    try manager.setBalance(addr, 2000);
    var balance = try manager.getBalance(addr);
    try std.testing.expectEqual(@as(u256, 2000), balance);

    // Revert
    manager.revert();
    balance = try manager.getBalance(addr);
    try std.testing.expectEqual(@as(u256, 1000), balance);
}

test "StateManager - checkpoint commit" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };

    // Initial state
    try manager.setBalance(addr, 1000);
    try manager.checkpoint();

    // Modify
    try manager.setBalance(addr, 2000);

    // Commit
    manager.commit();

    // Changes should persist
    const balance = try manager.getBalance(addr);
    try std.testing.expectEqual(@as(u256, 2000), balance);
}

test "StateManager - snapshot and revert" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };

    // Initial state
    try manager.setBalance(addr, 1000);

    // Take snapshot
    const snap_id = try manager.snapshot();

    // Modify
    try manager.setBalance(addr, 2000);
    var balance = try manager.getBalance(addr);
    try std.testing.expectEqual(@as(u256, 2000), balance);

    // Revert to snapshot
    try manager.revertToSnapshot(snap_id);
    balance = try manager.getBalance(addr);
    try std.testing.expectEqual(@as(u256, 1000), balance);
}

test "StateManager - multiple snapshots" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };

    // Level 0
    try manager.setBalance(addr, 1000);

    // Snapshot 1
    const snap1 = try manager.snapshot();
    try manager.setBalance(addr, 2000);

    // Snapshot 2
    const snap2 = try manager.snapshot();
    try manager.setBalance(addr, 3000);

    // Verify current state
    var balance = try manager.getBalance(addr);
    try std.testing.expectEqual(@as(u256, 3000), balance);

    // Revert to snapshot 2
    try manager.revertToSnapshot(snap2);
    balance = try manager.getBalance(addr);
    try std.testing.expectEqual(@as(u256, 2000), balance);

    // Revert to snapshot 1
    try manager.revertToSnapshot(snap1);
    balance = try manager.getBalance(addr);
    try std.testing.expectEqual(@as(u256, 1000), balance);
}

test "StateManager - invalid snapshot" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    // Try to revert to non-existent snapshot
    const result = manager.revertToSnapshot(999);
    try std.testing.expectError(error.InvalidSnapshot, result);
}

test "StateManager - snapshot clears newer snapshots" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };

    try manager.setBalance(addr, 1000);

    const snap1 = try manager.snapshot();
    try manager.setBalance(addr, 2000);

    const snap2 = try manager.snapshot();
    try manager.setBalance(addr, 3000);

    // Revert to snap1 should clear snap2
    try manager.revertToSnapshot(snap1);

    // snap2 should no longer be valid
    const result = manager.revertToSnapshot(snap2);
    try std.testing.expectError(error.InvalidSnapshot, result);
}

test "StateManager - revertToSnapshot rejects snapshot unwound by raw revert" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    try manager.setBalance(addr, 1000);

    // Outer checkpoint, then a snapshot recorded at depth 1
    try manager.checkpoint();
    const snap = try manager.snapshot();
    try manager.setBalance(addr, 2000);

    // Raw reverts unwind past the snapshot: depth 2 -> 0 < target depth 1
    manager.revert();
    manager.revert();

    try std.testing.expectError(error.InvalidSnapshot, manager.revertToSnapshot(snap));
    try std.testing.expectEqual(@as(u256, 1000), try manager.getBalance(addr));
}

test "StateManager - revertToSnapshot rejects snapshot consumed by raw commit" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    try manager.setBalance(addr, 1000);

    const snap = try manager.snapshot();
    try manager.setBalance(addr, 2000);

    // Raw commit pops the snapshot's checkpoint: nothing is left to revert to
    manager.commit();

    try std.testing.expectError(error.InvalidSnapshot, manager.revertToSnapshot(snap));
    try std.testing.expectEqual(@as(u256, 2000), try manager.getBalance(addr));
    try std.testing.expectEqual(@as(usize, 0), manager.getCheckpointDepth());
}

test "StateManager - consumed snapshot stays invalid after the depth is reused" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    try manager.setBalance(addr, 1000);

    const snap = try manager.snapshot();
    try manager.setBalance(addr, 2000);
    manager.commit();

    // An unrelated checkpoint now occupies the consumed snapshot's depth
    try manager.checkpoint();
    try manager.setBalance(addr, 3000);

    try std.testing.expectError(error.InvalidSnapshot, manager.revertToSnapshot(snap));
    try std.testing.expectEqual(@as(u256, 3000), try manager.getBalance(addr));
    try std.testing.expectEqual(@as(usize, 1), manager.getCheckpointDepth());

    // A snapshot consumed by a raw revert is invalid as well
    const snap2 = try manager.snapshot();
    manager.revert();
    try manager.checkpoint();
    try std.testing.expectError(error.InvalidSnapshot, manager.revertToSnapshot(snap2));
}

test "StateManager - raw commit of an inner checkpoint keeps the outer snapshot" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    try manager.setBalance(addr, 1000);

    const snap = try manager.snapshot();
    try manager.checkpoint();
    try manager.setBalance(addr, 2000);
    manager.commit();

    try manager.revertToSnapshot(snap);
    try std.testing.expectEqual(@as(u256, 1000), try manager.getBalance(addr));
    try std.testing.expectEqual(@as(usize, 0), manager.getCheckpointDepth());

    // A snapshot is single-use
    try std.testing.expectError(error.InvalidSnapshot, manager.revertToSnapshot(snap));
}

test "StateManager - snapshot is atomic under OOM" {
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{});
    const allocator = failing.allocator();

    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    try manager.setBalance(addr, 1000);
    try manager.setStorage(addr, 42, 9999);
    try manager.setCode(addr, &[_]u8{ 0x60, 0x60 });

    // Fail each allocation inside snapshot() in turn until one succeeds
    var fail_index: usize = 0;
    var failures: usize = 0;
    const snap = while (true) {
        const depth = manager.getCheckpointDepth();
        const counter = manager.snapshot_counter;
        const live = manager.snapshots.items.len;
        const capacity = manager.snapshots.capacity;

        failing.fail_index = failing.alloc_index + fail_index;
        const result = manager.snapshot();
        failing.fail_index = std.math.maxInt(usize);

        const id = result catch |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            try std.testing.expectEqual(depth, manager.getCheckpointDepth());
            try std.testing.expectEqual(depth, manager.journaled_state.storage_cache.checkpoints.items.len);
            try std.testing.expectEqual(depth, manager.journaled_state.contract_cache.checkpoints.items.len);
            try std.testing.expectEqual(depth, manager.journaled_state.cleared_storage_accounts.checkpoints.items.len);
            try std.testing.expectEqual(counter, manager.snapshot_counter);
            try std.testing.expectEqual(live, manager.snapshots.items.len);
            try std.testing.expectEqual(@as(u256, 1000), try manager.getBalance(addr));
            try std.testing.expectEqual(@as(u256, 9999), try manager.getStorage(addr, 42));
            failures += 1;
            // The bookkeeping reservation survives a failed attempt, so the
            // next attempt makes one allocation fewer before the checkpoint:
            // the same index then targets the next checkpoint allocation.
            if (manager.snapshots.capacity == capacity) fail_index += 1;
            continue;
        };
        break id;
    };

    // At least the bookkeeping reservation and one cache clone were failed
    try std.testing.expect(failures >= 2);
    try std.testing.expectEqual(@as(u64, 0), snap);
    try std.testing.expectEqual(@as(usize, 1), manager.getCheckpointDepth());
    try std.testing.expectEqual(@as(u64, 1), manager.snapshot_counter);

    // The snapshot that finally succeeded is fully usable
    try manager.setBalance(addr, 2000);
    try manager.revertToSnapshot(snap);
    try std.testing.expectEqual(@as(u256, 1000), try manager.getBalance(addr));
    try std.testing.expectEqual(@as(usize, 0), manager.getCheckpointDepth());
}

test "StateManager - retireOldestSnapshot bounds undo_log across >64 snapshots and restores every remaining snapshot" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x44} ++ @as([19]u8, @splat(0)) };
    const max_live: usize = 16;
    const total_snaps: usize = 96;

    var live_ids: [max_live]u64 = undefined;
    var live_len: usize = 0;

    // Seed initial state
    try manager.setBalance(addr, 1000);
    try manager.setNonce(addr, 0);
    try manager.setStorage(addr, 0, 1000);
    try manager.setCode(addr, &.{ 0x60, 0x00 });

    var step: usize = 0;
    while (step < total_snaps) : (step += 1) {
        const snap_id = try manager.snapshot();
        if (live_len == max_live) {
            const evicted = live_ids[0];
            try std.testing.expect(manager.retireOldestSnapshot(evicted));
            std.mem.copyForwards(u64, live_ids[0 .. max_live - 1], live_ids[1..max_live]);
            live_len -= 1;
            // Evicted snapshot can no longer be reverted to or retired again
            try std.testing.expect(!manager.retireOldestSnapshot(evicted));
            try std.testing.expectError(error.InvalidSnapshot, manager.revertToSnapshot(evicted));
        }
        live_ids[live_len] = snap_id;
        live_len += 1;

        // Mutate accounts, storage, contract code, and cleared storage after each snapshot
        const next_val: u64 = @intCast(step + 1);
        try manager.setBalance(addr, 1000 + next_val);
        try manager.setNonce(addr, next_val);
        try manager.setStorage(addr, 0, 1000 + next_val);
        try manager.setStorage(addr, @as(u256, next_val), next_val * 10);
        const code = [_]u8{ 0x60, @truncate(next_val) };
        try manager.setCode(addr, &code);
        if (step == total_snaps - 5) {
            try manager.markStorageCleared(addr);
        }
    }

    // Undo logs must stay bounded to only the live window (not proportional to 96 snapshots)
    try std.testing.expectEqual(max_live, manager.snapshots.items.len);
    try std.testing.expectEqual(max_live, manager.getCheckpointDepth());
    try std.testing.expect(manager.journaled_state.account_cache.undo_log.items.len <= max_live * 2);
    try std.testing.expect(manager.journaled_state.contract_cache.undo_log.items.len <= max_live);
    // Non-oldest snapshot cannot be retired
    try std.testing.expect(!manager.retireOldestSnapshot(live_ids[1]));

    // Revert every single remaining live snapshot from newest to oldest and verify exact state
    var i: usize = live_len;
    while (i > 0) {
        i -= 1;
        const expected_step = total_snaps - live_len + i;
        try manager.revertToSnapshot(live_ids[i]);
        try std.testing.expectEqual(@as(u256, 1000 + expected_step), try manager.getBalance(addr));
        try std.testing.expectEqual(@as(u64, @intCast(expected_step)), try manager.getNonce(addr));
        const expected_code = [_]u8{ 0x60, @truncate(expected_step) };
        try std.testing.expectEqualSlices(u8, &expected_code, try manager.getCode(addr));
        const expected_cleared = expected_step > total_snaps - 5;
        try std.testing.expectEqual(expected_cleared, manager.isStorageCleared(addr));
        if (!expected_cleared) {
            try std.testing.expectEqual(@as(u256, 1000 + expected_step), try manager.getStorage(addr, 0));
        }
    }

    try std.testing.expectEqual(@as(usize, 0), manager.getCheckpointDepth());
    try std.testing.expectEqual(@as(usize, 0), manager.journaled_state.account_cache.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), manager.journaled_state.storage_cache.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), manager.journaled_state.contract_cache.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), manager.journaled_state.cleared_storage_accounts.undo_log.items.len);
}

test "StateManager - retireOldestSnapshot refuses when a raw checkpoint sits at depth 0" {
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x55} ++ @as([19]u8, @splat(0)) };
    try manager.setBalance(addr, 100);

    try manager.checkpoint();
    try manager.setBalance(addr, 200);

    const snap = try manager.snapshot();
    try manager.setBalance(addr, 300);

    // Snapshot is at depth 1 (behind the raw checkpoint at depth 0), so retiring it must fail safely
    try std.testing.expect(!manager.retireOldestSnapshot(snap));
    try std.testing.expectEqual(@as(usize, 2), manager.getCheckpointDepth());

    try manager.revertToSnapshot(snap);
    try std.testing.expectEqual(@as(u256, 200), try manager.getBalance(addr));

    manager.revert();
    try std.testing.expectEqual(@as(u256, 100), try manager.getBalance(addr));
}

test "StateManager - fork read-only accessors and markStorageCleared" {
    const allocator = std.testing.allocator;
    var backend = try ForkBackend.ForkBackend.init(allocator, "latest", .{});
    defer backend.deinit();

    const MockCtx = struct {
        fork: *ForkBackend.ForkBackend,
        rpc_calls: usize = 0,

        fn resolve(context: ?*anyopaque) !void {
            const ctx: *@This() = @ptrCast(@alignCast(context.?));
            while (ctx.fork.nextRequest()) |req| {
                ctx.rpc_calls += 1;
                switch (req.kind) {
                    .account_proof => {
                        try ctx.fork.continueRequest(req.id, "{\"nonce\":\"0x3\",\"balance\":\"0x2710\"}");
                    },
                    .storage_proof => {
                        try ctx.fork.continueRequest(
                            req.id,
                            "{\"nonce\":\"0x3\",\"balance\":\"0x2710\",\"storageProof\":[{\"key\":\"0x1\",\"value\":\"0xdead\"}]}",
                        );
                    },
                    .code => {
                        try ctx.fork.continueRequest(req.id, "\"0x60ff\"");
                    },
                }
            }
        }
    };

    var mock = MockCtx{ .fork = &backend };
    backend.sync_resolver = .{ .context = &mock, .resolve = MockCtx.resolve };

    var manager = try StateManager.init(allocator, &backend);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x77} ++ @as([19]u8, @splat(0)) };

    // Read-only queries return remote fork state without polluting overlay caches
    try std.testing.expectEqual(@as(u256, 0x2710), try manager.getBalanceReadOnly(addr));
    try std.testing.expectEqual(@as(u64, 3), try manager.getNonceReadOnly(addr));
    try std.testing.expectEqual(@as(u256, 0xdead), try manager.getStorageReadOnly(addr, 1));
    try std.testing.expectEqualSlices(u8, &.{ 0x60, 0xff }, try manager.getCodeReadOnly(addr));
    try std.testing.expectEqual(@as(usize, 0), manager.journaled_state.account_cache.count());
    try std.testing.expectEqual(@as(usize, 0), manager.journaled_state.storage_cache.count());
    try std.testing.expectEqual(@as(usize, 0), manager.journaled_state.contract_cache.count());

    // Snapshot + markStorageCleared hides remote fork storage cleanly
    const snap = try manager.snapshot();
    try manager.markStorageCleared(addr);
    try std.testing.expect(manager.isStorageCleared(addr));
    try std.testing.expectEqual(@as(u256, 0), try manager.getStorageReadOnly(addr, 1));
    try std.testing.expectEqual(@as(u256, 0), try manager.getStorage(addr, 1));

    // Mutating balance logs only 1 undo entry and reverts back to clean uncached state
    try manager.setBalance(addr, 0x9999);
    try std.testing.expectEqual(@as(usize, 1), manager.journaled_state.account_cache.undo_log.items.len);
    try std.testing.expectEqual(@as(u256, 0x9999), try manager.getBalanceReadOnly(addr));

    try manager.revertToSnapshot(snap);
    try std.testing.expect(!manager.isStorageCleared(addr));
    try std.testing.expectEqual(@as(usize, 0), manager.journaled_state.account_cache.count());
    try std.testing.expectEqual(@as(u256, 0x2710), try manager.getBalanceReadOnly(addr));
    try std.testing.expectEqual(@as(u256, 0xdead), try manager.getStorageReadOnly(addr, 1));
}

// StateBackend tests
const state_backend_enabled = JournaledState.state_backend_enabled;

test "StateManager backend - accessors read the backend without dirtying the overlay" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = StateBackendMod.MemoryBackend.init(allocator);
    defer memory.deinit();
    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const bytecode = [_]u8{ 0x60, 0x60, 0x60, 0x40 };
    const code_hash = try memory.putCode(&bytecode);
    try memory.putAccount(addr, .{
        .nonce = 5,
        .balance = 1000,
        .code_hash = code_hash,
        .storage_root = primitives.Hash.ZERO,
    });
    try memory.putStorage(addr, 42, 9999);

    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();
    try std.testing.expect(!manager.hasBackend());
    manager.attachBackend(memory.backend());
    try std.testing.expect(manager.hasBackend());

    try manager.checkpoint();
    try std.testing.expectEqual(@as(u256, 1000), try manager.getBalance(addr));
    try std.testing.expectEqual(@as(u64, 5), try manager.getNonce(addr));
    try std.testing.expectEqual(@as(u256, 9999), try manager.getStorage(addr, 42));
    try std.testing.expectEqualSlices(u8, &bytecode, try manager.getCode(addr));
    try std.testing.expectEqual(@as(u256, 1000), try manager.getBalanceReadOnly(addr));
    try std.testing.expectEqual(@as(u64, 5), try manager.getNonceReadOnly(addr));
    try std.testing.expectEqual(@as(u256, 9999), try manager.getStorageReadOnly(addr, 42));
    try std.testing.expectEqualSlices(u8, &bytecode, try manager.getCodeReadOnly(addr));
    try std.testing.expectEqual(AccountPresence.non_empty, try manager.accountPresence(addr));
    try std.testing.expect(try manager.hasStorage(addr));

    var accounts = manager.dirtyAccounts();
    try std.testing.expect(accounts.next() == null);
    var storage = manager.dirtyStorage();
    try std.testing.expect(storage.next() == null);
    var code = manager.dirtyCode();
    try std.testing.expect(code.next() == null);
    var cleared = manager.clearedStorageAccounts();
    try std.testing.expect(cleared.next() == null);
    var deleted = manager.deletedAccounts();
    try std.testing.expect(deleted.next() == null);
    try std.testing.expectEqual(@as(usize, 0), manager.journaled_state.account_cache.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), manager.journaled_state.storage_cache.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), manager.journaled_state.contract_cache.undo_log.items.len);
    manager.commit();

    manager.detachBackend();
    try std.testing.expect(!manager.hasBackend());
    try std.testing.expectEqual(@as(u256, 0), try manager.getBalance(addr));
}

test "StateManager backend - setBalance and setNonce preserve the rest of a backend account" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = StateBackendMod.MemoryBackend.init(allocator);
    defer memory.deinit();
    const addr = Address{ .bytes = [_]u8{0x12} ++ @as([19]u8, @splat(0)) };
    const bytecode = [_]u8{ 0x60, 0x0d };
    const code_hash = try memory.putCode(&bytecode);
    try memory.putAccount(addr, .{
        .nonce = 5,
        .balance = 1000,
        .code_hash = code_hash,
        .storage_root = primitives.Hash.ZERO,
    });

    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();
    manager.attachBackend(memory.backend());

    try manager.setBalance(addr, 2000);
    try std.testing.expectEqual(@as(u256, 2000), try manager.getBalance(addr));
    try std.testing.expectEqual(@as(u64, 5), try manager.getNonce(addr));
    try manager.setNonce(addr, 6);
    try std.testing.expectEqual(@as(u256, 2000), try manager.getBalance(addr));
    try std.testing.expectEqual(@as(u64, 6), try manager.getNonce(addr));
    // The code hash carried over, so the backend bytecode still resolves
    try std.testing.expectEqualSlices(u8, &bytecode, try manager.getCode(addr));

    // Exactly one dirty account, no dirty code or storage
    var count: usize = 0;
    var accounts = manager.dirtyAccounts();
    while (accounts.next()) |entry| {
        count += 1;
        try std.testing.expectEqualSlices(u8, &code_hash, &entry.value_ptr.code_hash);
    }
    try std.testing.expectEqual(@as(usize, 1), count);
    var code = manager.dirtyCode();
    try std.testing.expect(code.next() == null);
    var storage = manager.dirtyStorage();
    try std.testing.expect(storage.next() == null);
}

test "StateManager backend - deleteAccount is undone by revert and revertToSnapshot, kept by commit" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = StateBackendMod.MemoryBackend.init(allocator);
    defer memory.deinit();
    const addr = Address{ .bytes = [_]u8{0x13} ++ @as([19]u8, @splat(0)) };
    try memory.putAccount(addr, .{
        .nonce = 1,
        .balance = 777,
        .code_hash = primitives.Hash.ZERO,
        .storage_root = primitives.Hash.ZERO,
    });
    try memory.putStorage(addr, 1, 0x111);

    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();
    manager.attachBackend(memory.backend());

    // revert
    try manager.checkpoint();
    try manager.deleteAccount(addr);
    try std.testing.expect(manager.isAccountDeleted(addr));
    try std.testing.expectEqual(@as(u256, 0), try manager.getBalance(addr));
    try std.testing.expectEqual(@as(u256, 0), try manager.getStorage(addr, 1));
    try std.testing.expectEqual(AccountPresence.absent, try manager.accountPresence(addr));
    try std.testing.expect(!try manager.hasStorage(addr));
    manager.revert();
    try std.testing.expect(!manager.isAccountDeleted(addr));
    try std.testing.expectEqual(@as(u256, 777), try manager.getBalance(addr));
    try std.testing.expectEqual(@as(u256, 0x111), try manager.getStorage(addr, 1));

    // revertToSnapshot through a nested snapshot
    const outer = try manager.snapshot();
    try manager.setBalance(addr, 888);
    _ = try manager.snapshot();
    try manager.deleteAccount(addr);
    try std.testing.expectEqual(@as(u256, 0), try manager.getBalance(addr));
    try manager.revertToSnapshot(outer);
    try std.testing.expect(!manager.isAccountDeleted(addr));
    try std.testing.expectEqual(@as(u256, 777), try manager.getBalance(addr));

    // setBalance after a delete starts from the empty account, not the disk one
    try manager.checkpoint();
    try manager.deleteAccount(addr);
    try manager.setBalance(addr, 5);
    try std.testing.expectEqual(@as(u256, 5), try manager.getBalance(addr));
    try std.testing.expectEqual(@as(u64, 0), try manager.getNonce(addr));
    manager.revert();
    try std.testing.expectEqual(@as(u64, 1), try manager.getNonce(addr));

    // commit
    try manager.checkpoint();
    try manager.deleteAccount(addr);
    manager.commit();
    try std.testing.expect(manager.isAccountDeleted(addr));
    try std.testing.expectEqual(@as(u256, 0), try manager.getBalance(addr));
    var deleted = manager.deletedAccounts();
    try std.testing.expectEqualSlices(u8, &addr.bytes, &deleted.next().?.bytes);
    try std.testing.expect(deleted.next() == null);
}

test "StateManager backend - resetOverlay keeps the backend and invalidates snapshots" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = StateBackendMod.MemoryBackend.init(allocator);
    defer memory.deinit();
    const addr = Address{ .bytes = [_]u8{0x14} ++ @as([19]u8, @splat(0)) };
    const other = Address{ .bytes = [_]u8{0x15} ++ @as([19]u8, @splat(0)) };
    try memory.putAccount(addr, .{
        .nonce = 1,
        .balance = 100,
        .code_hash = primitives.Hash.ZERO,
        .storage_root = primitives.Hash.ZERO,
    });
    try memory.putStorage(addr, 1, 0x111);

    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();
    manager.attachBackend(memory.backend());

    const snap0 = try manager.snapshot();
    try manager.setBalance(addr, 200);
    try manager.setStorage(addr, 1, 0x999);
    try manager.setCode(other, &.{ 0x01, 0x02 });
    const snap1 = try manager.snapshot();
    try manager.markStorageCleared(addr);
    try manager.deleteAccount(other);

    // Simulate the persisting caller flushing the block to the backend
    try memory.putAccount(addr, .{
        .nonce = 1,
        .balance = 200,
        .code_hash = primitives.Hash.ZERO,
        .storage_root = primitives.Hash.ZERO,
    });
    manager.resetOverlay();

    try std.testing.expect(manager.hasBackend());
    try std.testing.expectEqual(@as(usize, 0), manager.getCheckpointDepth());
    try std.testing.expectEqual(@as(usize, 0), manager.snapshots.items.len);
    try std.testing.expectError(error.InvalidSnapshot, manager.revertToSnapshot(snap1));
    try std.testing.expectError(error.InvalidSnapshot, manager.revertToSnapshot(snap0));

    var accounts = manager.dirtyAccounts();
    try std.testing.expect(accounts.next() == null);
    var storage = manager.dirtyStorage();
    try std.testing.expect(storage.next() == null);
    var code = manager.dirtyCode();
    try std.testing.expect(code.next() == null);
    var cleared = manager.clearedStorageAccounts();
    try std.testing.expect(cleared.next() == null);
    var deleted = manager.deletedAccounts();
    try std.testing.expect(deleted.next() == null);

    // Reads come from the backend's new committed state, not a stale read cache
    try std.testing.expectEqual(@as(u256, 200), try manager.getBalance(addr));
    try std.testing.expectEqual(@as(u256, 0x111), try manager.getStorage(addr, 1));
    try std.testing.expect(!manager.isStorageCleared(addr));
    try std.testing.expect(!manager.isAccountDeleted(other));

    // New snapshots get fresh IDs and work normally
    const snap2 = try manager.snapshot();
    try std.testing.expect(snap2 > snap1);
    try manager.setBalance(addr, 300);
    try manager.revertToSnapshot(snap2);
    try std.testing.expectEqual(@as(u256, 200), try manager.getBalance(addr));
}

test "StateManager - presence, hasStorage, dirty iterators, and resetOverlay work without a backend" {
    // Runs in both -Dstate-backend modes
    const allocator = std.testing.allocator;
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();

    const addr = Address{ .bytes = [_]u8{0x16} ++ @as([19]u8, @splat(0)) };
    try std.testing.expect(!manager.hasBackend());
    try std.testing.expect(!manager.isAccountDeleted(addr));
    try std.testing.expectEqual(AccountPresence.absent, try manager.accountPresence(addr));
    try std.testing.expect(!try manager.hasStorage(addr));

    const snap = try manager.snapshot();
    try manager.setBalance(addr, 1);
    try manager.setStorage(addr, 3, 4);
    try manager.setCode(addr, &.{0x00});
    try std.testing.expectEqual(AccountPresence.non_empty, try manager.accountPresence(addr));
    try std.testing.expect(try manager.hasStorage(addr));

    var accounts = manager.dirtyAccounts();
    try std.testing.expect(accounts.next() != null);
    try std.testing.expect(accounts.next() == null);
    var storage = manager.dirtyStorage();
    const entry = storage.next().?;
    try std.testing.expectEqual(@as(u256, 3), entry.slot);
    try std.testing.expectEqual(@as(u256, 4), entry.value);
    try std.testing.expect(storage.next() == null);
    var code = manager.dirtyCode();
    try std.testing.expect(code.next() != null);
    try std.testing.expect(code.next() == null);

    manager.resetOverlay();
    try std.testing.expectEqual(@as(usize, 0), manager.getCheckpointDepth());
    try std.testing.expectError(error.InvalidSnapshot, manager.revertToSnapshot(snap));
    try std.testing.expectEqual(AccountPresence.absent, try manager.accountPresence(addr));
    try std.testing.expect(!try manager.hasStorage(addr));
    try std.testing.expectEqual(@as(u256, 0), try manager.getBalance(addr));
}

test "StateManager backend - clearing code alone overrides the backend code hash until revert" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;
    var memory = StateBackendMod.MemoryBackend.init(allocator);
    defer memory.deinit();
    const bytecode = [_]u8{ 0x60, 0x01 };
    const code_hash = try memory.putCode(&bytecode);
    var manager = try StateManager.init(allocator, null);
    defer manager.deinit();
    manager.attachBackend(memory.backend());

    const addresses = [_]Address{
        .{ .bytes = @splat(0x17) },
        .{ .bytes = @splat(0x18) },
        .{ .bytes = @splat(0x19) },
    };
    for (addresses, 0..) |addr, i| {
        try memory.putAccount(addr, .{
            .nonce = @intFromBool(i == 1),
            .balance = @intFromBool(i == 2),
            .code_hash = code_hash,
            .storage_root = primitives.Hash.ZERO,
        });
        try std.testing.expectEqual(AccountPresence.non_empty, try manager.accountPresence(addr));
    }

    try manager.checkpoint();
    for (addresses, 0..) |addr, i| {
        try manager.setCode(addr, &.{});
        try std.testing.expectEqualSlices(u8, &.{}, try manager.getCode(addr));
        const expected: AccountPresence = if (i == 0) .empty else .non_empty;
        try std.testing.expectEqual(expected, try manager.accountPresence(addr));
    }
    var accounts = manager.dirtyAccounts();
    try std.testing.expect(accounts.next() == null);
    manager.revert();
    for (addresses) |addr| {
        try std.testing.expectEqual(AccountPresence.non_empty, try manager.accountPresence(addr));
        try std.testing.expectEqualSlices(u8, &bytecode, try manager.getCode(addr));
    }
}
