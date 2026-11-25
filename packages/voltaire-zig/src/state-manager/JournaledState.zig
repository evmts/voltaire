//! JournaledState - Dual-cache state orchestrator
//!
//! Wraps three StateCache instances (account, storage, contract) and coordinates
//! between normal cache and optional fork backend.
//!
//! ## Read Cascade
//! - Check normal cache first
//! - If miss and fork_backend present, fetch from remote and cache
//! - Otherwise return default value
//!
//! ## Write Flow
//! - All writes go to normal cache only
//! - Fork backend is read-only
//!
//! ## Checkpoint Operations
//! - Delegates checkpoint/revert/commit to all three caches synchronously
//! - All caches stay in sync (same checkpoint depth)
//!
//! ## Usage
//! ```zig
//! const JournaledState = @import("state-manager").JournaledState;
//!
//! var state = try JournaledState.init(allocator, fork_backend);
//! defer state.deinit();
//!
//! // Read operations cascade through fork backend
//! const account = try state.getAccount(address);
//! const value = try state.getStorage(address, slot);
//! const code = try state.getCode(address);
//!
//! // Write operations go to normal cache only
//! try state.putAccount(address, account);
//! try state.putStorage(address, slot, value);
//! try state.putCode(address, code);
//!
//! // Checkpoint operations sync across all caches
//! try state.checkpoint();
//! state.revert(); // or state.commit()
//! ```

const std = @import("std");
const primitives = @import("primitives");
const Address = primitives.Address;
const StateCache = @import("StateCache.zig");
const ForkBackend = @import("ForkBackend.zig");

/// Dual-cache state manager: normal cache + fork cache
pub const JournaledState = struct {
    allocator: std.mem.Allocator,

    // Normal cache (source of truth after modifications)
    account_cache: StateCache.AccountCache,
    storage_cache: StateCache.StorageCache,
    contract_cache: StateCache.ContractCache,
    cleared_storage_accounts: StateCache.ClearedStorageCache,

    // Fork backend (optional, for remote state)
    fork_backend: ?*ForkBackend.ForkBackend,

    pub fn init(
        allocator: std.mem.Allocator,
        fork_backend: ?*ForkBackend.ForkBackend,
    ) !JournaledState {
        return .{
            .allocator = allocator,
            .account_cache = try StateCache.AccountCache.init(allocator),
            .storage_cache = try StateCache.StorageCache.init(allocator),
            .contract_cache = try StateCache.ContractCache.init(allocator),
            .cleared_storage_accounts = try StateCache.ClearedStorageCache.init(allocator),
            .fork_backend = fork_backend,
        };
    }

    pub fn deinit(self: *JournaledState) void {
        self.account_cache.deinit();
        self.storage_cache.deinit();
        self.contract_cache.deinit();
        self.cleared_storage_accounts.deinit();
    }

    /// Get account (normal cache → fork backend → default)
    pub fn getAccount(self: *JournaledState, address: Address) !StateCache.AccountState {
        if (self.account_cache.get(address)) |account| {
            return account;
        }

        if (self.fork_backend) |fork| {
            const account = try fork.fetchAccount(address);
            try self.account_cache.put(address, account);
            return account;
        }

        return StateCache.AccountState.init();
    }

    /// Read-only account lookup (normal cache → fork backend → default).
    /// Does not insert fork-fetched accounts into `account_cache` or record undo entries.
    pub fn getAccountReadOnly(self: *JournaledState, address: Address) !StateCache.AccountState {
        if (self.account_cache.get(address)) |account| {
            return account;
        }

        if (self.fork_backend) |fork| {
            return try fork.fetchAccount(address);
        }

        return StateCache.AccountState.init();
    }

    /// Put account (normal cache only)
    pub fn putAccount(self: *JournaledState, address: Address, account: StateCache.AccountState) !void {
        try self.account_cache.put(address, account);
    }

    /// Get storage (normal cache → cleared storage → fork backend → zero)
    pub fn getStorage(self: *JournaledState, address: Address, slot: u256) !u256 {
        // Check normal cache first
        if (self.storage_cache.get(address, slot)) |value| {
            return value;
        }

        // Account storage was cleared locally; do not fall through to fork backend
        if (self.cleared_storage_accounts.contains(address)) {
            return 0;
        }

        // Check fork backend
        if (self.fork_backend) |fork| {
            const value = try fork.fetchStorage(address, slot);
            // Cache in normal cache
            try self.storage_cache.put(address, slot, value);
            return value;
        }

        // Return zero if not found
        return 0;
    }

    /// Read-only storage lookup (normal cache → cleared storage → fork backend → zero).
    /// Does not insert fork-fetched slots into `storage_cache` or record undo entries.
    pub fn getStorageReadOnly(self: *JournaledState, address: Address, slot: u256) !u256 {
        if (self.storage_cache.get(address, slot)) |value| {
            return value;
        }

        if (self.cleared_storage_accounts.contains(address)) {
            return 0;
        }

        if (self.fork_backend) |fork| {
            return try fork.fetchStorage(address, slot);
        }

        return 0;
    }

    /// Put storage (normal cache only)
    pub fn putStorage(self: *JournaledState, address: Address, slot: u256, value: u256) !void {
        try self.storage_cache.put(address, slot, value);
    }

    /// Mark an account's storage as cleared and zero any locally cached slots.
    /// Subsequent reads for uncached slots return 0 instead of querying the fork backend.
    /// Atomic under OOM and fully checkpointed/reversible.
    pub fn markStorageCleared(self: *JournaledState, address: Address) !void {
        try self.cleared_storage_accounts.ensureMarkCapacity();
        try self.storage_cache.zeroAccountStorage(address);
        self.cleared_storage_accounts.markAssumeCapacity(address);
    }

    /// Return whether `address` has been marked as having cleared storage.
    pub fn isStorageCleared(self: *const JournaledState, address: Address) bool {
        return self.cleared_storage_accounts.contains(address);
    }

    /// Get code (normal cache → fork backend → empty)
    pub fn getCode(self: *JournaledState, address: Address) ![]const u8 {
        // Check normal cache first
        if (self.contract_cache.get(address)) |code| {
            return code;
        }

        // Check fork backend
        if (self.fork_backend) |fork| {
            const code = try fork.fetchCode(address);
            // Cache in normal cache
            try self.contract_cache.put(address, code);
            return code;
        }

        // Return empty code if not found
        return &[_]u8{};
    }

    /// Read-only code lookup (normal cache → fork backend → empty).
    /// Does not insert fork-fetched bytecode into `contract_cache` or record undo entries.
    pub fn getCodeReadOnly(self: *JournaledState, address: Address) ![]const u8 {
        if (self.contract_cache.get(address)) |code| {
            return code;
        }

        if (self.fork_backend) |fork| {
            return try fork.fetchCode(address);
        }

        return &[_]u8{};
    }

    /// Put code (normal cache only)
    pub fn putCode(self: *JournaledState, address: Address, code: []const u8) !void {
        try self.contract_cache.put(address, code);
    }

    /// Checkpoint all caches.
    ///
    /// Atomic: if a later cache fails to checkpoint (OOM), the checkpoints
    /// already pushed on the earlier caches are popped, so all caches
    /// keep the same checkpoint depth. `commit` drops the just-pushed
    /// snapshot and leaves live state untouched.
    pub fn checkpoint(self: *JournaledState) !void {
        try self.account_cache.checkpoint();
        errdefer self.account_cache.commit();
        try self.storage_cache.checkpoint();
        errdefer self.storage_cache.commit();
        try self.contract_cache.checkpoint();
        errdefer self.contract_cache.commit();
        try self.cleared_storage_accounts.checkpoint();
    }

    /// Revert all caches
    pub fn revert(self: *JournaledState) void {
        self.account_cache.revert();
        self.storage_cache.revert();
        self.contract_cache.revert();
        self.cleared_storage_accounts.revert();
    }

    /// Commit all caches
    pub fn commit(self: *JournaledState) void {
        self.account_cache.commit();
        self.storage_cache.commit();
        self.contract_cache.commit();
        self.cleared_storage_accounts.commit();
    }

    /// Retire the oldest (bottom) checkpoint across all caches and discard
    /// undo-log entries that precede the new oldest checkpoint.
    pub fn retireOldestCheckpoint(self: *JournaledState) void {
        self.account_cache.retireOldestCheckpoint();
        self.storage_cache.retireOldestCheckpoint();
        self.contract_cache.retireOldestCheckpoint();
        self.cleared_storage_accounts.retireOldestCheckpoint();
    }

    /// Clear all caches (including fork cache)
    pub fn clearCaches(self: *JournaledState) void {
        self.account_cache.clear();
        self.storage_cache.clear();
        self.contract_cache.clear();
        self.cleared_storage_accounts.clear();
        if (self.fork_backend) |fork| {
            fork.clearCaches();
        }
    }
};

// Tests
test "JournaledState - basic operations without fork" {
    const allocator = std.testing.allocator;
    var state = try JournaledState.init(allocator, null);
    defer state.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ [_]u8{0} ** 19 };
    const account = StateCache.AccountState{
        .nonce = 5,
        .balance = 1000,
        .code_hash = primitives.Hash.ZERO,
        .storage_root = primitives.Hash.ZERO,
    };

    // Put and get account
    try state.putAccount(addr, account);
    const retrieved = try state.getAccount(addr);
    try std.testing.expectEqual(@as(u64, 5), retrieved.nonce);
    try std.testing.expectEqual(@as(u256, 1000), retrieved.balance);

    // Put and get storage
    try state.putStorage(addr, 42, 9999);
    const value = try state.getStorage(addr, 42);
    try std.testing.expectEqual(@as(u256, 9999), value);

    // Put and get code
    const code = [_]u8{ 0x60, 0x60, 0x60, 0x40 };
    try state.putCode(addr, &code);
    const retrieved_code = try state.getCode(addr);
    try std.testing.expectEqualSlices(u8, &code, retrieved_code);
}

test "JournaledState - checkpoint and revert" {
    const allocator = std.testing.allocator;
    var state = try JournaledState.init(allocator, null);
    defer state.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ [_]u8{0} ** 19 };
    const account1 = StateCache.AccountState{
        .nonce = 5,
        .balance = 1000,
        .code_hash = primitives.Hash.ZERO,
        .storage_root = primitives.Hash.ZERO,
    };

    // Initial state
    try state.putAccount(addr, account1);
    try state.putStorage(addr, 42, 100);

    // Checkpoint
    try state.checkpoint();

    // Modify after checkpoint
    const account2 = StateCache.AccountState{
        .nonce = 10,
        .balance = 2000,
        .code_hash = primitives.Hash.ZERO,
        .storage_root = primitives.Hash.ZERO,
    };
    try state.putAccount(addr, account2);
    try state.putStorage(addr, 42, 200);

    // Verify modified state
    const modified_account = try state.getAccount(addr);
    try std.testing.expectEqual(@as(u64, 10), modified_account.nonce);
    const modified_value = try state.getStorage(addr, 42);
    try std.testing.expectEqual(@as(u256, 200), modified_value);

    // Revert
    state.revert();

    // Verify reverted state
    const reverted_account = try state.getAccount(addr);
    try std.testing.expectEqual(@as(u64, 5), reverted_account.nonce);
    try std.testing.expectEqual(@as(u256, 1000), reverted_account.balance);
    const reverted_value = try state.getStorage(addr, 42);
    try std.testing.expectEqual(@as(u256, 100), reverted_value);
}

test "JournaledState - checkpoint and commit" {
    const allocator = std.testing.allocator;
    var state = try JournaledState.init(allocator, null);
    defer state.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ [_]u8{0} ** 19 };
    const account1 = StateCache.AccountState{
        .nonce = 5,
        .balance = 1000,
        .code_hash = primitives.Hash.ZERO,
        .storage_root = primitives.Hash.ZERO,
    };

    // Initial state
    try state.putAccount(addr, account1);
    try state.checkpoint();

    // Modify
    const account2 = StateCache.AccountState{
        .nonce = 10,
        .balance = 2000,
        .code_hash = primitives.Hash.ZERO,
        .storage_root = primitives.Hash.ZERO,
    };
    try state.putAccount(addr, account2);

    // Commit
    state.commit();

    // Changes should persist
    const committed_account = try state.getAccount(addr);
    try std.testing.expectEqual(@as(u64, 10), committed_account.nonce);
    try std.testing.expectEqual(@as(u256, 2000), committed_account.balance);
}

test "JournaledState - default values without fork" {
    const allocator = std.testing.allocator;
    var state = try JournaledState.init(allocator, null);
    defer state.deinit();

    const addr = Address{ .bytes = [_]u8{0x99} ++ [_]u8{0} ** 19 };

    // Should return default values for non-existent data
    const account = try state.getAccount(addr);
    try std.testing.expectEqual(@as(u64, 0), account.nonce);
    try std.testing.expectEqual(@as(u256, 0), account.balance);

    const value = try state.getStorage(addr, 42);
    try std.testing.expectEqual(@as(u256, 0), value);

    const code = try state.getCode(addr);
    try std.testing.expectEqual(@as(usize, 0), code.len);
}

test "JournaledState - nested checkpoints" {
    const allocator = std.testing.allocator;
    var state = try JournaledState.init(allocator, null);
    defer state.deinit();

    const addr = Address{ .bytes = [_]u8{0x11} ++ [_]u8{0} ** 19 };

    // Level 0
    try state.putStorage(addr, 1, 100);

    // Level 1
    try state.checkpoint();
    try state.putStorage(addr, 1, 200);

    // Level 2
    try state.checkpoint();
    try state.putStorage(addr, 1, 300);

    // Verify level 2
    var value = try state.getStorage(addr, 1);
    try std.testing.expectEqual(@as(u256, 300), value);

    // Revert to level 1
    state.revert();
    value = try state.getStorage(addr, 1);
    try std.testing.expectEqual(@as(u256, 200), value);

    // Revert to level 0
    state.revert();
    value = try state.getStorage(addr, 1);
    try std.testing.expectEqual(@as(u256, 100), value);
}

test "JournaledState - checkpoint is atomic under OOM" {
    const addr1 = Address{ .bytes = [_]u8{0x11} ++ [_]u8{0} ** 19 };
    const addr2 = Address{ .bytes = [_]u8{0x22} ++ [_]u8{0} ** 19 };
    const code = [_]u8{ 0x60, 0x60, 0x60, 0x40 };

    // Fail every allocation index in turn so each of the three cache
    // checkpoints (and each allocation inside them) is exercised.
    var saw_failure = false;
    var saw_success = false;
    var fail_index: usize = 0;
    while (fail_index < 64) : (fail_index += 1) {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{});
        const allocator = failing.allocator();

        var state = try JournaledState.init(allocator, null);
        defer state.deinit();

        try state.putAccount(addr1, .{
            .nonce = 5,
            .balance = 1000,
            .code_hash = primitives.Hash.ZERO,
            .storage_root = primitives.Hash.ZERO,
        });
        try state.putAccount(addr2, StateCache.AccountState.init());
        try state.putStorage(addr1, 1, 100);
        try state.putStorage(addr2, 2, 200);
        try state.putCode(addr1, &code);
        try state.putCode(addr2, &code);
        try state.checkpoint();
        // Fill checkpoint stacks to exact capacity so the next checkpoint() must
        // grow every cache's checkpoints array, exercising every errdefer path.
        while (state.account_cache.checkpoints.items.len < state.account_cache.checkpoints.capacity) {
            try state.checkpoint();
        }

        const depth = state.account_cache.checkpoints.items.len;
        try std.testing.expect(depth >= 1);

        failing.fail_index = failing.alloc_index + fail_index;
        if (state.checkpoint()) |_| {
            saw_success = true;
            try std.testing.expectEqual(depth + 1, state.account_cache.checkpoints.items.len);
            try std.testing.expectEqual(depth + 1, state.storage_cache.checkpoints.items.len);
            try std.testing.expectEqual(depth + 1, state.contract_cache.checkpoints.items.len);
            try std.testing.expectEqual(depth + 1, state.cleared_storage_accounts.checkpoints.items.len);
        } else |err| {
            saw_failure = true;
            try std.testing.expectEqual(error.OutOfMemory, err);
            // Depths stay synchronized at the pre-call depth
            try std.testing.expectEqual(depth, state.account_cache.checkpoints.items.len);
            try std.testing.expectEqual(depth, state.storage_cache.checkpoints.items.len);
            try std.testing.expectEqual(depth, state.contract_cache.checkpoints.items.len);
            try std.testing.expectEqual(depth, state.cleared_storage_accounts.checkpoints.items.len);
        }
        failing.fail_index = std.math.maxInt(usize);

        // Live state is untouched either way
        try std.testing.expectEqual(@as(u64, 5), (try state.getAccount(addr1)).nonce);
        try std.testing.expectEqual(@as(u256, 100), try state.getStorage(addr1, 1));
        try std.testing.expectEqual(@as(u256, 200), try state.getStorage(addr2, 2));
        try std.testing.expectEqualSlices(u8, &code, try state.getCode(addr1));

        // deinit under std.testing.allocator proves zero leaks
    }
    try std.testing.expect(saw_failure);
    try std.testing.expect(saw_success);
}

test "JournaledState - fork cleared storage blocks remote fallback and reverts cleanly" {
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
                    .storage_proof => {
                        const val_hex = if (req.slot == 1)
                            "0x111"
                        else if (req.slot == 2)
                            "0x222"
                        else if (req.slot == 3)
                            "0x333"
                        else
                            "0x0";
                        var buf: [256]u8 = undefined;
                        const resp = std.fmt.bufPrint(
                            &buf,
                            "{{\"nonce\":\"0x1\",\"balance\":\"0x10\",\"storageProof\":[{{\"key\":\"0x{x}\",\"value\":\"{s}\"}}]}}",
                            .{ req.slot, val_hex },
                        ) catch unreachable;
                        try ctx.fork.continueRequest(req.id, resp);
                    },
                    .account_proof => {
                        try ctx.fork.continueRequest(req.id, "{\"nonce\":\"0x1\",\"balance\":\"0x10\"}");
                    },
                    .code => {
                        try ctx.fork.continueRequest(req.id, "\"0x602a\"");
                    },
                }
            }
        }
    };

    var mock = MockCtx{ .fork = &backend };
    backend.sync_resolver = .{ .context = &mock, .resolve = MockCtx.resolve };

    var state = try JournaledState.init(allocator, &backend);
    defer state.deinit();

    const addr = Address{ .bytes = [_]u8{0xaa} ++ [_]u8{0} ** 19 };

    // Populate slot 1 locally via fork read; leave slots 2 & 3 only on remote fork
    try std.testing.expectEqual(@as(u256, 0x111), try state.getStorage(addr, 1));
    try std.testing.expectEqual(@as(usize, 1), mock.rpc_calls);
    try std.testing.expect(!state.isStorageCleared(addr));

    // Checkpoint and clear storage
    try state.checkpoint();
    try state.markStorageCleared(addr);
    try std.testing.expect(state.isStorageCleared(addr));

    // Cached slot 1 is now 0, uncached slots 2 & 3 return 0 WITHOUT querying fork
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 1));
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 2));
    try std.testing.expectEqual(@as(u256, 0), try state.getStorageReadOnly(addr, 3));
    try std.testing.expectEqual(@as(usize, 1), mock.rpc_calls);

    // Subsequent local write overrides cleared storage, while other slots stay 0
    try state.putStorage(addr, 2, 0x999);
    try std.testing.expectEqual(@as(u256, 0x999), try state.getStorage(addr, 2));
    try std.testing.expectEqual(@as(u256, 0x999), try state.getStorageReadOnly(addr, 2));
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 3));
    try std.testing.expectEqual(@as(usize, 1), mock.rpc_calls);

    // Revert restores cleared flag, cached slot 1, and fork fallback for slot 2
    state.revert();
    try std.testing.expect(!state.isStorageCleared(addr));
    try std.testing.expectEqual(@as(u256, 0x111), try state.getStorage(addr, 1));
    try std.testing.expectEqual(@as(u256, 0x222), try state.getStorage(addr, 2));
    try std.testing.expectEqual(@as(usize, 2), mock.rpc_calls);

    // Committed clear persists across retireOldestCheckpoint and commit
    try state.checkpoint();
    try state.markStorageCleared(addr);
    try state.checkpoint();
    state.retireOldestCheckpoint();
    state.commit();
    try std.testing.expect(state.isStorageCleared(addr));
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 3));
    try std.testing.expectEqual(@as(usize, 2), mock.rpc_calls);
}

test "JournaledState - read-only fork queries do not pollute dirty caches or undo logs" {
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
                        try ctx.fork.continueRequest(req.id, "{\"nonce\":\"0x7\",\"balance\":\"0x1388\"}");
                    },
                    .storage_proof => {
                        try ctx.fork.continueRequest(
                            req.id,
                            "{\"nonce\":\"0x7\",\"balance\":\"0x1388\",\"storageProof\":[{\"key\":\"0xa\",\"value\":\"0xcafe\"}]}",
                        );
                    },
                    .code => {
                        try ctx.fork.continueRequest(req.id, "\"0x60016002\"");
                    },
                }
            }
        }
    };

    var mock = MockCtx{ .fork = &backend };
    backend.sync_resolver = .{ .context = &mock, .resolve = MockCtx.resolve };

    var state = try JournaledState.init(allocator, &backend);
    defer state.deinit();

    const addr = Address{ .bytes = [_]u8{0xbb} ++ [_]u8{0} ** 19 };

    // Activate a checkpoint to verify read-only queries also write zero undo-log entries
    try state.checkpoint();

    const account = try state.getAccountReadOnly(addr);
    try std.testing.expectEqual(@as(u64, 7), account.nonce);
    try std.testing.expectEqual(@as(u256, 0x1388), account.balance);

    const slot_val = try state.getStorageReadOnly(addr, 10);
    try std.testing.expectEqual(@as(u256, 0xcafe), slot_val);

    const code = try state.getCodeReadOnly(addr);
    try std.testing.expectEqualSlices(u8, &.{ 0x60, 0x01, 0x60, 0x02 }, code);

    // Dirty overlay caches and undo logs remain completely untouched
    try std.testing.expectEqual(@as(usize, 0), state.account_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.storage_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.contract_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.account_cache.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.storage_cache.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.contract_cache.undo_log.items.len);

    // Repeat queries are served from ForkBackend's own cache without extra RPC calls
    const rpc_before = mock.rpc_calls;
    try std.testing.expectEqual(@as(u256, 0x1388), (try state.getAccountReadOnly(addr)).balance);
    try std.testing.expectEqual(@as(u256, 0xcafe), try state.getStorageReadOnly(addr, 10));
    try std.testing.expectEqualSlices(u8, &.{ 0x60, 0x01, 0x60, 0x02 }, try state.getCodeReadOnly(addr));
    try std.testing.expectEqual(rpc_before, mock.rpc_calls);

    // Local writes still shadow fork state for read-only queries
    try state.putAccount(addr, .{
        .nonce = 99,
        .balance = 42,
        .code_hash = primitives.Hash.ZERO,
        .storage_root = primitives.Hash.ZERO,
    });
    try state.putStorage(addr, 10, 0xbeef);
    try state.putCode(addr, &.{ 0xfe });
    try std.testing.expectEqual(@as(u64, 99), (try state.getAccountReadOnly(addr)).nonce);
    try std.testing.expectEqual(@as(u256, 0xbeef), try state.getStorageReadOnly(addr, 10));
    try std.testing.expectEqualSlices(u8, &.{ 0xfe }, try state.getCodeReadOnly(addr));

    state.revert();
    try std.testing.expectEqual(@as(usize, 0), state.account_cache.count());
    try std.testing.expectEqual(@as(u64, 7), (try state.getAccountReadOnly(addr)).nonce);
}
