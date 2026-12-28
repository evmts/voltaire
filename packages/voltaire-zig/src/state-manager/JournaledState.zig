//! JournaledState - Dual-cache state orchestrator
//!
//! Wraps three StateCache instances (account, storage, contract) and coordinates
//! between normal cache and optional fork backend.
//!
//! ## Read Cascade
//! - Check normal cache first
//! - If the account carries a tombstone (`deleteAccount`), return the default value
//! - If miss and a StateBackend is attached, read it through the read caches
//!   (never the normal cache, never the undo logs)
//! - If miss and fork_backend present, fetch from remote and cache
//! - Otherwise return default value
//!
//! ## Persistent Backend (`-Dstate-backend`, default true)
//! - `attachBackend` plugs in a read-only disk-backed `StateBackend`
//! - Reads are not writes: backend results live in per-block read caches
//! - `dirtyAccounts`/`dirtyStorage`/`dirtyCode`/`clearedStorageAccounts`/
//!   `deletedAccounts` enumerate what was written, plus anything read from an
//!   attached fork. Do not attach both a backend and a fork to state you persist
//! - `resetOverlay` drops the overlay and read caches after a block is persisted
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
const StateBackendMod = @import("StateBackend.zig");
const StateBackend = StateBackendMod.StateBackend;
const AccountPresence = StateBackendMod.AccountPresence;

/// Whether StateBackend support is compiled in (`-Dstate-backend`, default true).
/// When false, the backend fields below are `void` and every backend branch
/// is comptime-dead.
pub const state_backend_enabled: bool = @import("voltaire_build_options").state_backend;

const ReadStorageKey = struct { address: Address, slot: u256 };
/// address -> backend account, `null` when the backend has no account there
const ReadAccountCache = std.AutoHashMap(Address, ?StateCache.AccountState);
const ReadStorageCache = std.AutoHashMap(ReadStorageKey, u256);
/// code_hash -> owned bytecode
const ReadCodeCache = std.AutoHashMap([32]u8, []u8);

/// One written storage slot yielded by `JournaledState.dirtyStorage`.
pub const DirtyStorageEntry = struct {
    address: Address,
    slot: u256,
    value: u256,
};

/// Flat iterator over every storage slot in the write overlay.
/// Invalidated by any storage write, revert, or `resetOverlay`.
pub const DirtyStorageIterator = struct {
    accounts: std.AutoHashMap(Address, std.AutoHashMap(u256, u256)).Iterator,
    address: Address = undefined,
    slots: ?std.AutoHashMap(u256, u256).Iterator = null,

    pub fn next(self: *DirtyStorageIterator) ?DirtyStorageEntry {
        while (true) {
            if (self.slots) |*slots| {
                if (slots.next()) |entry| {
                    return .{ .address = self.address, .slot = entry.key_ptr.*, .value = entry.value_ptr.* };
                }
            }
            const account = self.accounts.next() orelse return null;
            self.address = account.key_ptr.*;
            self.slots = account.value_ptr.iterator();
        }
    }
};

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

    // Persistent read-only backend (optional, for disk-backed state)
    backend: if (state_backend_enabled) ?StateBackend else void,
    // Journaled account tombstones: reads for these addresses never fall
    // through to `backend` or `fork_backend`.
    deleted_accounts: if (state_backend_enabled) StateCache.ClearedStorageCache else void,
    // Backend read caches. Not journaled: they mirror committed backend
    // state, which checkpoints and reverts cannot change.
    read_account_cache: if (state_backend_enabled) ReadAccountCache else void,
    read_storage_cache: if (state_backend_enabled) ReadStorageCache else void,
    read_code_cache: if (state_backend_enabled) ReadCodeCache else void,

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
            .backend = if (state_backend_enabled) null else {},
            .deleted_accounts = if (state_backend_enabled) try StateCache.ClearedStorageCache.init(allocator) else {},
            .read_account_cache = if (state_backend_enabled) ReadAccountCache.init(allocator) else {},
            .read_storage_cache = if (state_backend_enabled) ReadStorageCache.init(allocator) else {},
            .read_code_cache = if (state_backend_enabled) ReadCodeCache.init(allocator) else {},
        };
    }

    pub fn deinit(self: *JournaledState) void {
        self.account_cache.deinit();
        self.storage_cache.deinit();
        self.contract_cache.deinit();
        self.cleared_storage_accounts.deinit();
        if (comptime state_backend_enabled) {
            self.deleted_accounts.deinit();
            self.read_account_cache.deinit();
            self.read_storage_cache.deinit();
            var it = self.read_code_cache.valueIterator();
            while (it.next()) |code| self.allocator.free(code.*);
            self.read_code_cache.deinit();
        }
    }

    /// Attach a persistent read-only backend. Reads that miss the overlay
    /// consult it before the fork backend and cache results in read caches
    /// that never enter the overlay or its undo logs.
    ///
    /// The caller keeps ownership of the backend and must keep it alive until
    /// `detachBackend` or `deinit`. Drops cached storage roots and the read
    /// caches left by a previous backend, which invalidates slices returned by
    /// earlier `getCode` calls that were served from it. Overlay writes and
    /// tombstones are kept.
    ///
    /// Do not persist state that also has a fork backend. The overlay stores
    /// accounts and code fetched from the fork, but storage reads return this
    /// backend's zeros, so the database would hold a contract without storage.
    pub fn attachBackend(self: *JournaledState, backend: StateBackend) void {
        if (comptime !state_backend_enabled) @compileError("attachBackend requires -Dstate-backend=true");
        self.clearReadCaches();
        self.storage_cache.cached_roots.clearRetainingCapacity();
        self.backend = backend;
    }

    /// Detach the persistent backend and drop cached storage roots and its read
    /// caches, which invalidates slices returned by earlier `getCode` calls
    /// that were served from it. Overlay writes and tombstones are kept.
    /// No-op when no backend is attached.
    pub fn detachBackend(self: *JournaledState) void {
        if (comptime !state_backend_enabled) return;
        if (self.backend == null) return;
        self.clearReadCaches();
        self.storage_cache.cached_roots.clearRetainingCapacity();
        self.backend = null;
    }

    /// Return whether a persistent backend is attached.
    pub fn hasBackend(self: *const JournaledState) bool {
        if (comptime !state_backend_enabled) return false;
        return self.backend != null;
    }

    fn clearReadCaches(self: *JournaledState) void {
        self.read_account_cache.clearRetainingCapacity();
        self.read_storage_cache.clearRetainingCapacity();
        var it = self.read_code_cache.valueIterator();
        while (it.next()) |code| self.allocator.free(code.*);
        self.read_code_cache.clearRetainingCapacity();
    }

    /// Backend account lookup through `read_account_cache`.
    /// `null` means the backend has no account at `address`.
    fn backendAccount(self: *JournaledState, backend: StateBackend, address: Address) !?StateCache.AccountState {
        if (self.read_account_cache.get(address)) |cached| return cached;
        const account = try backend.getAccount(address);
        try self.read_account_cache.put(address, account);
        return account;
    }

    /// Backend storage lookup through `read_storage_cache`.
    fn backendStorage(self: *JournaledState, backend: StateBackend, address: Address, slot: u256) !u256 {
        const key = ReadStorageKey{ .address = address, .slot = slot };
        if (self.read_storage_cache.get(key)) |cached| return cached;
        const value = try backend.getStorage(address, slot);
        try self.read_storage_cache.put(key, value);
        return value;
    }

    /// Backend code lookup through `read_code_cache`, keyed by the account's
    /// code hash. The overlay account's hash wins when set; otherwise the
    /// backend account's hash is used. Returns `null` when the account has no
    /// code hash or the backend does not hold that bytecode.
    fn backendCode(self: *JournaledState, backend: StateBackend, address: Address) !?[]const u8 {
        var hash = primitives.Hash.ZERO;
        if (self.account_cache.get(address)) |account| hash = account.code_hash;
        if (std.mem.eql(u8, &hash, &primitives.Hash.ZERO)) {
            const account = try self.backendAccount(backend, address) orelse return null;
            hash = account.code_hash;
        }
        if (std.mem.eql(u8, &hash, &primitives.Hash.ZERO)) return null;
        if (std.mem.eql(u8, &hash, &primitives.State.EMPTY_CODE_HASH)) return null;

        if (self.read_code_cache.get(hash)) |code| return code;

        var out = std.ArrayList(u8).empty;
        defer out.deinit(self.allocator);
        if (!try backend.getCode(hash, &out, self.allocator)) return null;
        try self.read_code_cache.ensureUnusedCapacity(1);
        const code = try out.toOwnedSlice(self.allocator);
        self.read_code_cache.putAssumeCapacity(hash, code);
        return code;
    }

    /// Get account (normal cache → tombstone → backend → fork backend → default).
    /// Backend reads land in `read_account_cache`, never in `account_cache`.
    pub fn getAccount(self: *JournaledState, address: Address) !StateCache.AccountState {
        if (self.account_cache.get(address)) |account| {
            return account;
        }

        if (comptime state_backend_enabled) {
            if (self.deleted_accounts.contains(address)) return StateCache.AccountState.init();
            if (self.backend) |backend| {
                if (try self.backendAccount(backend, address)) |account| return account;
            }
        }

        if (self.fork_backend) |fork| {
            const account = try fork.fetchAccount(address);
            try self.account_cache.put(address, account);
            return account;
        }

        return StateCache.AccountState.init();
    }

    /// Read-only account lookup (normal cache → tombstone → backend → fork backend → default).
    /// Does not insert fork-fetched accounts into `account_cache` or record undo entries.
    pub fn getAccountReadOnly(self: *JournaledState, address: Address) !StateCache.AccountState {
        if (self.account_cache.get(address)) |account| {
            return account;
        }

        if (comptime state_backend_enabled) {
            if (self.deleted_accounts.contains(address)) return StateCache.AccountState.init();
            if (self.backend) |backend| {
                if (try self.backendAccount(backend, address)) |account| return account;
            }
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

    /// Get storage (normal cache → cleared storage → tombstone → backend → fork backend → zero).
    /// An attached backend is authoritative: its value (0 for unset slots) is
    /// returned without consulting the fork backend, and lands in
    /// `read_storage_cache`, never in `storage_cache`.
    pub fn getStorage(self: *JournaledState, address: Address, slot: u256) !u256 {
        // Check normal cache first
        if (self.storage_cache.get(address, slot)) |value| {
            return value;
        }

        // Account storage was cleared locally; do not fall through to fork backend
        if (self.cleared_storage_accounts.contains(address)) {
            return 0;
        }

        if (comptime state_backend_enabled) {
            if (self.deleted_accounts.contains(address)) return 0;
            if (self.backend) |backend| return try self.backendStorage(backend, address, slot);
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

    /// Read-only storage lookup (normal cache → cleared storage → tombstone → backend → fork backend → zero).
    /// Does not insert fork-fetched slots into `storage_cache` or record undo entries.
    pub fn getStorageReadOnly(self: *JournaledState, address: Address, slot: u256) !u256 {
        if (self.storage_cache.get(address, slot)) |value| {
            return value;
        }

        if (self.cleared_storage_accounts.contains(address)) {
            return 0;
        }

        if (comptime state_backend_enabled) {
            if (self.deleted_accounts.contains(address)) return 0;
            if (self.backend) |backend| return try self.backendStorage(backend, address, slot);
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

    /// Get code (normal cache → tombstone → backend → fork backend → empty).
    /// Backend bytecode lands in `read_code_cache`, never in `contract_cache`.
    /// A slice served from the backend stays valid until `resetOverlay`,
    /// `attachBackend`, `detachBackend`, `clearCaches`, or `deinit`.
    pub fn getCode(self: *JournaledState, address: Address) ![]const u8 {
        // Check normal cache first
        if (self.contract_cache.get(address)) |code| {
            return code;
        }

        if (comptime state_backend_enabled) {
            if (self.deleted_accounts.contains(address)) return &[_]u8{};
            if (self.backend) |backend| {
                if (try self.backendCode(backend, address)) |code| return code;
            }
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

    /// Read-only code lookup (normal cache → tombstone → backend → fork backend → empty).
    /// Does not insert fork-fetched bytecode into `contract_cache` or record undo entries.
    pub fn getCodeReadOnly(self: *JournaledState, address: Address) ![]const u8 {
        if (self.contract_cache.get(address)) |code| {
            return code;
        }

        if (comptime state_backend_enabled) {
            if (self.deleted_accounts.contains(address)) return &[_]u8{};
            if (self.backend) |backend| {
                if (try self.backendCode(backend, address)) |code| return code;
            }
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

    /// Delete an account: drop its overlay account, code, and storage, and
    /// record a journaled tombstone so reads return the empty default instead
    /// of falling through to the backend or fork backend.
    ///
    /// `revert` of an enclosing checkpoint removes the tombstone and restores
    /// the dropped overlay entries; `commit` keeps the tombstone. Writes after
    /// the delete re-create the account in the overlay while the tombstone
    /// keeps hiding the old backend account, code, and storage.
    /// Atomic under OOM.
    pub fn deleteAccount(self: *JournaledState, address: Address) !void {
        if (comptime !state_backend_enabled) @compileError("deleteAccount requires -Dstate-backend=true");
        // Reserve everything first so no cache changes unless all of them can.
        try self.deleted_accounts.ensureMarkCapacity();
        try self.account_cache.ensureDeleteCapacity();
        try self.contract_cache.ensureDeleteCapacity();
        try self.storage_cache.ensureDeleteCapacity();
        _ = self.account_cache.deleteAssumeCapacity(address);
        _ = self.contract_cache.deleteAssumeCapacity(address);
        self.storage_cache.deleteAccountAssumeCapacity(address);
        self.deleted_accounts.markAssumeCapacity(address);
    }

    /// Return whether `address` carries a tombstone from `deleteAccount`.
    pub fn isAccountDeleted(self: *const JournaledState, address: Address) bool {
        if (comptime !state_backend_enabled) return false;
        return self.deleted_accounts.contains(address);
    }

    /// Classify an account as `absent`, `empty`, or `non_empty`.
    ///
    /// Lookup order: overlay account → overlay code → tombstone → backend →
    /// fork backend. Never writes to the overlay. A fork backend cannot tell
    /// an absent account from an empty one, so a fork account with zero
    /// nonce, zero balance, and no code is reported as `absent`.
    pub fn accountPresence(self: *JournaledState, address: Address) !AccountPresence {
        const overlay_code = self.contract_cache.get(address);
        if (self.account_cache.get(address)) |overlay| {
            var account = overlay;
            if (comptime state_backend_enabled) {
                // A zero code hash is unset, not cleared: `getCode` still reads the backend's code.
                if (overlay_code == null and account.nonce == 0 and account.balance == 0 and
                    std.mem.eql(u8, &account.code_hash, &primitives.Hash.ZERO) and
                    !self.deleted_accounts.contains(address))
                {
                    if (self.backend) |backend| {
                        if (try self.backendAccount(backend, address)) |stored| account.code_hash = stored.code_hash;
                    }
                }
            }
            return existingAccountPresence(account, overlay_code);
        }
        if (overlay_code) |code| {
            if (code.len != 0) return .non_empty;
        }

        if (comptime state_backend_enabled) {
            if (self.deleted_accounts.contains(address)) return .absent;
            if (self.backend) |backend| {
                if (try self.backendAccount(backend, address)) |account| {
                    return existingAccountPresence(account, overlay_code);
                }
            }
        }

        if (self.fork_backend) |fork| {
            const account = try fork.fetchAccount(address);
            if (account.nonce != 0 or account.balance != 0 or hasCodeHash(account)) {
                return existingAccountPresence(account, overlay_code);
            }
        }

        return .absent;
    }

    // An explicit code write, including a clear, overrides the stored hash
    // even if the account itself was never written to the overlay.
    fn existingAccountPresence(account: StateCache.AccountState, overlay_code: ?[]const u8) AccountPresence {
        if (account.nonce != 0 or account.balance != 0) return .non_empty;
        if (overlay_code) |code| return if (code.len != 0) .non_empty else .empty;
        return if (hasCodeHash(account)) .non_empty else .empty;
    }

    fn hasCodeHash(account: StateCache.AccountState) bool {
        return !std.mem.eql(u8, &account.code_hash, &primitives.Hash.ZERO) and
            !std.mem.eql(u8, &account.code_hash, &primitives.State.EMPTY_CODE_HASH);
    }

    /// Return whether `address` has any nonzero storage (EIP-7610 check).
    ///
    /// True if the overlay holds a nonzero slot for `address`. Otherwise
    /// false if its storage was cleared or the account was deleted. Otherwise
    /// the attached backend decides; without a backend the answer is false.
    ///
    /// The backend answer does not account for overlay writes that zeroed
    /// individual backend slots; clear the whole account with
    /// `markStorageCleared` or `deleteAccount` to override it.
    pub fn hasStorage(self: *JournaledState, address: Address) !bool {
        if (self.storage_cache.cache.getPtr(address)) |slots| {
            var it = slots.valueIterator();
            while (it.next()) |value| {
                if (value.* != 0) return true;
            }
        }

        if (self.cleared_storage_accounts.contains(address)) return false;

        if (comptime state_backend_enabled) {
            if (self.deleted_accounts.contains(address)) return false;
            if (self.backend) |backend| return try backend.hasStorage(address);
        }

        return false;
    }

    /// Iterate accounts written to the overlay. Backend reads never appear.
    /// In fork mode `getAccount` also stores fork-fetched accounts here.
    /// Invalidated by any account write, revert, or `resetOverlay`.
    pub fn dirtyAccounts(self: *JournaledState) std.AutoHashMap(Address, StateCache.AccountState).Iterator {
        return self.account_cache.iterator();
    }

    /// Iterate storage slots written to the overlay. Backend reads never appear.
    /// In fork mode `getStorage` also stores fork-fetched slots here.
    pub fn dirtyStorage(self: *JournaledState) DirtyStorageIterator {
        return .{ .accounts = self.storage_cache.cache.iterator() };
    }

    /// Iterate bytecode written to the overlay. Backend reads never appear.
    /// In fork mode `getCode` also stores fork-fetched bytecode here.
    pub fn dirtyCode(self: *JournaledState) std.AutoHashMap(Address, []const u8).Iterator {
        return self.contract_cache.cache.iterator();
    }

    /// Iterate accounts whose storage was cleared with `markStorageCleared`.
    pub fn clearedStorageAccounts(self: *JournaledState) std.AutoHashMap(Address, void).KeyIterator {
        return self.cleared_storage_accounts.map.keyIterator();
    }

    /// Iterate accounts tombstoned with `deleteAccount`. A persisting caller
    /// must remove each one's backend account, code reference, and storage
    /// before applying the dirty writes for the same address.
    pub fn deletedAccounts(self: *JournaledState) std.AutoHashMap(Address, void).KeyIterator {
        if (comptime !state_backend_enabled) @compileError("deletedAccounts requires -Dstate-backend=true");
        return self.deleted_accounts.map.keyIterator();
    }

    /// Drop the whole overlay: written accounts, storage, and code, cleared
    /// storage marks, tombstones, backend read caches, undo logs, and every
    /// open checkpoint. Keeps `backend` and `fork_backend` attached and does
    /// not touch the fork backend's own cache.
    ///
    /// Call after persisting a block's dirty state. Slices returned by
    /// earlier `getCode` calls are invalid afterwards.
    pub fn resetOverlay(self: *JournaledState) void {
        // Committing down to depth 0 releases the undo logs; clearing at
        // depth 0 then journals nothing.
        while (self.account_cache.checkpoints.items.len > 0) self.account_cache.commit();
        while (self.storage_cache.checkpoints.items.len > 0) self.storage_cache.commit();
        while (self.contract_cache.checkpoints.items.len > 0) self.contract_cache.commit();
        while (self.cleared_storage_accounts.checkpoints.items.len > 0) self.cleared_storage_accounts.commit();
        self.account_cache.clearAssumeCapacity();
        self.storage_cache.clearAssumeCapacity();
        self.contract_cache.clearAssumeCapacity();
        self.cleared_storage_accounts.clearAssumeCapacity();
        if (comptime state_backend_enabled) {
            while (self.deleted_accounts.checkpoints.items.len > 0) self.deleted_accounts.commit();
            self.deleted_accounts.clearAssumeCapacity();
            self.clearReadCaches();
        }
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
        if (comptime state_backend_enabled) {
            errdefer self.cleared_storage_accounts.commit();
            try self.deleted_accounts.checkpoint();
        }
    }

    /// Revert all caches
    pub fn revert(self: *JournaledState) void {
        // Undoing a cleared mark or tombstone exposes the storage behind it,
        // even when the overlay has no slot writes to undo.
        self.invalidateUnmarkedAccounts(&self.cleared_storage_accounts);
        if (comptime state_backend_enabled) self.invalidateUnmarkedAccounts(&self.deleted_accounts);
        self.account_cache.revert();
        self.storage_cache.revert();
        self.contract_cache.revert();
        self.cleared_storage_accounts.revert();
        if (comptime state_backend_enabled) self.deleted_accounts.revert();
    }

    fn invalidateUnmarkedAccounts(self: *JournaledState, marks: *const StateCache.ClearedStorageCache) void {
        const checkpoints = marks.checkpoints.items;
        if (checkpoints.len == 0) return;
        for (marks.undo_log.items[checkpoints[checkpoints.len - 1]..]) |entry| {
            self.storage_cache.invalidateAccount(entry.address);
        }
    }

    /// Commit all caches
    pub fn commit(self: *JournaledState) void {
        self.account_cache.commit();
        self.storage_cache.commit();
        self.contract_cache.commit();
        self.cleared_storage_accounts.commit();
        if (comptime state_backend_enabled) self.deleted_accounts.commit();
    }

    /// Retire the oldest (bottom) checkpoint across all caches and discard
    /// undo-log entries that precede the new oldest checkpoint.
    pub fn retireOldestCheckpoint(self: *JournaledState) void {
        self.account_cache.retireOldestCheckpoint();
        self.storage_cache.retireOldestCheckpoint();
        self.contract_cache.retireOldestCheckpoint();
        self.cleared_storage_accounts.retireOldestCheckpoint();
        if (comptime state_backend_enabled) self.deleted_accounts.retireOldestCheckpoint();
    }

    /// Clear all caches (including fork cache). `revert` of an enclosing
    /// checkpoint restores the overlay entries dropped here.
    ///
    /// Atomic: on `error.OutOfMemory` every cache is unchanged.
    pub fn clearCaches(self: *JournaledState) !void {
        // Reserve everything first so no cache changes unless all of them can.
        try self.account_cache.ensureClearCapacity();
        try self.storage_cache.ensureClearCapacity();
        try self.contract_cache.ensureClearCapacity();
        try self.cleared_storage_accounts.ensureClearCapacity();
        if (comptime state_backend_enabled) try self.deleted_accounts.ensureClearCapacity();
        self.account_cache.clearAssumeCapacity();
        self.storage_cache.clearAssumeCapacity();
        self.contract_cache.clearAssumeCapacity();
        self.cleared_storage_accounts.clearAssumeCapacity();
        if (comptime state_backend_enabled) {
            self.deleted_accounts.clearAssumeCapacity();
            self.clearReadCaches();
        }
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

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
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

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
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

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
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

    const addr = Address{ .bytes = [_]u8{0x99} ++ @as([19]u8, @splat(0)) };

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

    const addr = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };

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
    const addr1 = Address{ .bytes = [_]u8{0x11} ++ @as([19]u8, @splat(0)) };
    const addr2 = Address{ .bytes = [_]u8{0x22} ++ @as([19]u8, @splat(0)) };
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
            if (comptime state_backend_enabled) {
                try std.testing.expectEqual(depth + 1, state.deleted_accounts.checkpoints.items.len);
            }
        } else |err| {
            saw_failure = true;
            try std.testing.expectEqual(error.OutOfMemory, err);
            // Depths stay synchronized at the pre-call depth
            try std.testing.expectEqual(depth, state.account_cache.checkpoints.items.len);
            try std.testing.expectEqual(depth, state.storage_cache.checkpoints.items.len);
            try std.testing.expectEqual(depth, state.contract_cache.checkpoints.items.len);
            try std.testing.expectEqual(depth, state.cleared_storage_accounts.checkpoints.items.len);
            if (comptime state_backend_enabled) {
                try std.testing.expectEqual(depth, state.deleted_accounts.checkpoints.items.len);
            }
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

    const addr = Address{ .bytes = [_]u8{0xaa} ++ @as([19]u8, @splat(0)) };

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

    const addr = Address{ .bytes = [_]u8{0xbb} ++ @as([19]u8, @splat(0)) };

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
    try state.putCode(addr, &.{0xfe});
    try std.testing.expectEqual(@as(u64, 99), (try state.getAccountReadOnly(addr)).nonce);
    try std.testing.expectEqual(@as(u256, 0xbeef), try state.getStorageReadOnly(addr, 10));
    try std.testing.expectEqualSlices(u8, &.{0xfe}, try state.getCodeReadOnly(addr));

    state.revert();
    try std.testing.expectEqual(@as(usize, 0), state.account_cache.count());
    try std.testing.expectEqual(@as(u64, 7), (try state.getAccountReadOnly(addr)).nonce);
}

// StateBackend tests
const MemoryBackend = StateBackendMod.MemoryBackend;

fn backendTestAddress(byte: u8) Address {
    return .{ .bytes = [_]u8{byte} ++ @as([19]u8, @splat(0)) };
}

fn backendTestAccount(nonce: u64, balance: u256, code_hash: [32]u8) StateCache.AccountState {
    return .{
        .nonce = nonce,
        .balance = balance,
        .code_hash = code_hash,
        .storage_root = primitives.Hash.ZERO,
    };
}

fn expectOverlayUntouched(state: *JournaledState) !void {
    try std.testing.expectEqual(@as(usize, 0), state.account_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.storage_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.contract_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.cleared_storage_accounts.count());
    try std.testing.expectEqual(@as(usize, 0), state.deleted_accounts.count());
    try std.testing.expectEqual(@as(usize, 0), state.account_cache.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.storage_cache.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.contract_cache.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.cleared_storage_accounts.undo_log.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.deleted_accounts.undo_log.items.len);

    var accounts = state.dirtyAccounts();
    try std.testing.expect(accounts.next() == null);
    var storage = state.dirtyStorage();
    try std.testing.expect(storage.next() == null);
    var code = state.dirtyCode();
    try std.testing.expect(code.next() == null);
    var cleared = state.clearedStorageAccounts();
    try std.testing.expect(cleared.next() == null);
    var deleted = state.deletedAccounts();
    try std.testing.expect(deleted.next() == null);
}

test "JournaledState backend - reads never enter the overlay, undo logs, or dirty sets" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const addr = backendTestAddress(0xa1);
    const bytecode = [_]u8{ 0x60, 0x2a, 0x60, 0x00, 0x55 };
    const code_hash = try memory.putCode(&bytecode);
    try memory.putAccount(addr, backendTestAccount(7, 5000, code_hash));
    try memory.putStorage(addr, 10, 0xcafe);

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    try std.testing.expect(!state.hasBackend());
    state.attachBackend(memory.backend());
    try std.testing.expect(state.hasBackend());

    // An open checkpoint makes every overlay write produce an undo entry,
    // so empty undo logs prove reads wrote nothing.
    try state.checkpoint();

    const account = try state.getAccount(addr);
    try std.testing.expectEqual(@as(u64, 7), account.nonce);
    try std.testing.expectEqual(@as(u256, 5000), account.balance);
    try std.testing.expectEqualSlices(u8, &code_hash, &account.code_hash);
    try std.testing.expectEqual(@as(u256, 0xcafe), try state.getStorage(addr, 10));
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 11));
    try std.testing.expectEqualSlices(u8, &bytecode, try state.getCode(addr));
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(addr));
    try std.testing.expect(try state.hasStorage(addr));

    try expectOverlayUntouched(&state);

    // Read caches hold the results
    try std.testing.expectEqual(@as(usize, 1), state.read_account_cache.count());
    try std.testing.expectEqual(@as(usize, 2), state.read_storage_cache.count());
    try std.testing.expectEqual(@as(usize, 1), state.read_code_cache.count());

    // Repeat reads, including the read-only variants, are served from the
    // read caches without another backend call.
    try std.testing.expectEqual(@as(usize, 1), memory.account_reads);
    try std.testing.expectEqual(@as(usize, 2), memory.storage_reads);
    try std.testing.expectEqual(@as(usize, 1), memory.code_reads);
    try std.testing.expectEqual(@as(u64, 7), (try state.getAccount(addr)).nonce);
    try std.testing.expectEqual(@as(u64, 7), (try state.getAccountReadOnly(addr)).nonce);
    try std.testing.expectEqual(@as(u256, 0xcafe), try state.getStorage(addr, 10));
    try std.testing.expectEqual(@as(u256, 0xcafe), try state.getStorageReadOnly(addr, 10));
    try std.testing.expectEqual(@as(u256, 0), try state.getStorageReadOnly(addr, 11));
    try std.testing.expectEqualSlices(u8, &bytecode, try state.getCode(addr));
    try std.testing.expectEqualSlices(u8, &bytecode, try state.getCodeReadOnly(addr));
    try std.testing.expectEqual(@as(usize, 1), memory.account_reads);
    try std.testing.expectEqual(@as(usize, 2), memory.storage_reads);
    try std.testing.expectEqual(@as(usize, 1), memory.code_reads);

    // Reverting the checkpoint has nothing to undo and keeps the read caches
    state.revert();
    try expectOverlayUntouched(&state);
    try std.testing.expectEqual(@as(u256, 5000), (try state.getAccount(addr)).balance);
    try std.testing.expectEqual(@as(usize, 1), memory.account_reads);
}

test "JournaledState backend - absent accounts read as default and the miss is cached" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    const addr = backendTestAddress(0xa2);
    const account = try state.getAccount(addr);
    try std.testing.expectEqual(@as(u64, 0), account.nonce);
    try std.testing.expectEqual(@as(u256, 0), account.balance);
    try std.testing.expectEqual(@as(usize, 0), (try state.getCode(addr)).len);
    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(addr));
    _ = try state.getAccountReadOnly(addr);

    // One backend call answered all five account lookups
    try std.testing.expectEqual(@as(usize, 1), memory.account_reads);
    try std.testing.expectEqual(@as(usize, 0), memory.code_reads);
    try expectOverlayUntouched(&state);
}

test "JournaledState backend - overlay writes shadow backend state and revert exposes it again" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const addr = backendTestAddress(0xa3);
    const disk_code = [_]u8{ 0x60, 0x01 };
    const code_hash = try memory.putCode(&disk_code);
    try memory.putAccount(addr, backendTestAccount(1, 100, code_hash));
    try memory.putStorage(addr, 1, 0x111);
    try memory.putStorage(addr, 2, 0x222);

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    try state.checkpoint();
    try state.putAccount(addr, backendTestAccount(2, 999, code_hash));
    try state.putStorage(addr, 1, 0xaaa);
    try state.putCode(addr, &.{0xfe});

    try std.testing.expectEqual(@as(u256, 999), (try state.getAccount(addr)).balance);
    try std.testing.expectEqual(@as(u256, 999), (try state.getAccountReadOnly(addr)).balance);
    try std.testing.expectEqual(@as(u256, 0xaaa), try state.getStorage(addr, 1));
    try std.testing.expectEqual(@as(u256, 0x222), try state.getStorage(addr, 2));
    try std.testing.expectEqualSlices(u8, &.{0xfe}, try state.getCode(addr));
    try std.testing.expectEqualSlices(u8, &.{0xfe}, try state.getCodeReadOnly(addr));

    // Only the writes are dirty; the slot 2 read is not
    try std.testing.expectEqual(@as(usize, 1), state.account_cache.count());
    try std.testing.expectEqual(@as(usize, 1), state.storage_cache.count());
    try std.testing.expectEqual(@as(usize, 1), state.contract_cache.count());

    state.revert();
    try std.testing.expectEqual(@as(u256, 100), (try state.getAccount(addr)).balance);
    try std.testing.expectEqual(@as(u256, 0x111), try state.getStorage(addr, 1));
    try std.testing.expectEqualSlices(u8, &disk_code, try state.getCode(addr));
    try expectOverlayUntouched(&state);
}

test "JournaledState backend - markStorageCleared hides backend slots" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const addr = backendTestAddress(0xa4);
    try memory.putStorage(addr, 1, 0x111);
    try memory.putStorage(addr, 2, 0x222);

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    // Slot 1 is in the read cache before the clear; it must still read 0 after
    try std.testing.expectEqual(@as(u256, 0x111), try state.getStorage(addr, 1));

    try state.checkpoint();
    try state.markStorageCleared(addr);
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 1));
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 2));
    try std.testing.expectEqual(@as(u256, 0), try state.getStorageReadOnly(addr, 2));
    try std.testing.expectEqual(@as(usize, 1), memory.storage_reads);

    try state.putStorage(addr, 2, 0x999);
    try std.testing.expectEqual(@as(u256, 0x999), try state.getStorage(addr, 2));

    state.revert();
    try std.testing.expectEqual(@as(u256, 0x111), try state.getStorage(addr, 1));
    try std.testing.expectEqual(@as(u256, 0x222), try state.getStorage(addr, 2));
}

test "JournaledState backend - deleteAccount blocks resurrection, revert restores, commit keeps the tombstone" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const addr = backendTestAddress(0xa5);
    const disk_code = [_]u8{ 0x60, 0x01, 0x00 };
    const code_hash = try memory.putCode(&disk_code);
    try memory.putAccount(addr, backendTestAccount(4, 400, code_hash));
    try memory.putStorage(addr, 1, 0x111);

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    // Warm the read caches so the tombstone must override them too
    try std.testing.expectEqual(@as(u64, 4), (try state.getAccount(addr)).nonce);
    try std.testing.expectEqual(@as(u256, 0x111), try state.getStorage(addr, 1));
    try std.testing.expectEqualSlices(u8, &disk_code, try state.getCode(addr));

    // Overlay writes on top of the disk account
    try state.putAccount(addr, backendTestAccount(5, 500, code_hash));
    try state.putStorage(addr, 2, 0x222);
    try state.putCode(addr, &.{ 0xaa, 0xbb });

    try state.checkpoint();
    try state.deleteAccount(addr);
    try std.testing.expect(state.isAccountDeleted(addr));

    // Nothing falls through to the disk account
    const deleted = try state.getAccount(addr);
    try std.testing.expectEqual(@as(u64, 0), deleted.nonce);
    try std.testing.expectEqual(@as(u256, 0), deleted.balance);
    try std.testing.expectEqualSlices(u8, &primitives.Hash.ZERO, &deleted.code_hash);
    try std.testing.expectEqual(@as(u256, 0), (try state.getAccountReadOnly(addr)).balance);
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 1));
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 2));
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 3));
    try std.testing.expectEqual(@as(u256, 0), try state.getStorageReadOnly(addr, 1));
    try std.testing.expectEqual(@as(usize, 0), (try state.getCode(addr)).len);
    try std.testing.expectEqual(@as(usize, 0), (try state.getCodeReadOnly(addr)).len);
    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(addr));
    try std.testing.expect(!try state.hasStorage(addr));
    // Slot 3 was never read before the delete and must not reach the backend
    try std.testing.expectEqual(@as(usize, 1), memory.storage_reads);

    // Revert un-deletes: overlay writes and disk state are both visible again
    state.revert();
    try std.testing.expect(!state.isAccountDeleted(addr));
    try std.testing.expectEqual(@as(u64, 5), (try state.getAccount(addr)).nonce);
    try std.testing.expectEqual(@as(u256, 0x111), try state.getStorage(addr, 1));
    try std.testing.expectEqual(@as(u256, 0x222), try state.getStorage(addr, 2));
    try std.testing.expectEqualSlices(u8, &.{ 0xaa, 0xbb }, try state.getCode(addr));
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(addr));
    try std.testing.expect(try state.hasStorage(addr));

    // Commit keeps the tombstone
    try state.checkpoint();
    try state.deleteAccount(addr);
    state.commit();
    try std.testing.expect(state.isAccountDeleted(addr));
    try std.testing.expectEqual(@as(u64, 0), (try state.getAccount(addr)).nonce);
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 1));
    try std.testing.expectEqual(@as(usize, 0), (try state.getCode(addr)).len);
    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(addr));

    // The tombstone is the only dirty record left for this address
    try std.testing.expectEqual(@as(usize, 0), state.account_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.storage_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.contract_cache.count());
    var deleted_it = state.deletedAccounts();
    try std.testing.expectEqualSlices(u8, &addr.bytes, &deleted_it.next().?.bytes);
    try std.testing.expect(deleted_it.next() == null);
}

test "JournaledState backend - nested checkpoints revert a tombstone one level at a time" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const a = backendTestAddress(0xb1);
    const b = backendTestAddress(0xb2);
    try memory.putAccount(a, backendTestAccount(1, 10, primitives.Hash.ZERO));
    try memory.putAccount(b, backendTestAccount(2, 20, primitives.Hash.ZERO));

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    try state.checkpoint();
    try state.deleteAccount(a);
    try state.checkpoint();
    try state.deleteAccount(b);
    // Deleting twice is idempotent and adds no second undo entry
    try state.deleteAccount(b);
    try std.testing.expectEqual(@as(usize, 2), state.deleted_accounts.undo_log.items.len);

    try std.testing.expectEqual(@as(u256, 0), (try state.getAccount(a)).balance);
    try std.testing.expectEqual(@as(u256, 0), (try state.getAccount(b)).balance);

    // Inner revert restores only b
    state.revert();
    try std.testing.expectEqual(@as(u256, 0), (try state.getAccount(a)).balance);
    try std.testing.expectEqual(@as(u256, 20), (try state.getAccount(b)).balance);

    // Inner commit folds b's tombstone into the outer checkpoint
    try state.checkpoint();
    try state.deleteAccount(b);
    state.commit();
    try std.testing.expectEqual(@as(u256, 0), (try state.getAccount(b)).balance);

    // Outer revert restores both
    state.revert();
    try std.testing.expectEqual(@as(u256, 10), (try state.getAccount(a)).balance);
    try std.testing.expectEqual(@as(u256, 20), (try state.getAccount(b)).balance);
    try expectOverlayUntouched(&state);
}

test "JournaledState backend - tombstone survives retireOldestCheckpoint and a later revert un-deletes only newer deletes" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const a = backendTestAddress(0xb3);
    const b = backendTestAddress(0xb4);
    try memory.putAccount(a, backendTestAccount(1, 10, primitives.Hash.ZERO));
    try memory.putAccount(b, backendTestAccount(2, 20, primitives.Hash.ZERO));

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    try state.checkpoint();
    try state.deleteAccount(a);
    try state.checkpoint();
    try state.deleteAccount(b);

    // Retiring the bottom checkpoint makes a's delete permanent
    state.retireOldestCheckpoint();
    try std.testing.expectEqual(@as(usize, 1), state.deleted_accounts.checkpoints.items.len);
    try std.testing.expectEqual(state.account_cache.checkpoints.items.len, state.deleted_accounts.checkpoints.items.len);

    state.revert();
    try std.testing.expect(state.isAccountDeleted(a));
    try std.testing.expect(!state.isAccountDeleted(b));
    try std.testing.expectEqual(@as(u256, 0), (try state.getAccount(a)).balance);
    try std.testing.expectEqual(@as(u256, 20), (try state.getAccount(b)).balance);
}

test "JournaledState backend - re-creating a deleted account keeps old backend storage and code hidden" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const addr = backendTestAddress(0xa6);
    const old_code = [_]u8{ 0x60, 0x0a };
    const old_hash = try memory.putCode(&old_code);
    try memory.putAccount(addr, backendTestAccount(9, 900, old_hash));
    try memory.putStorage(addr, 1, 0x111);
    try memory.putStorage(addr, 2, 0x222);

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    try state.deleteAccount(addr);

    // Re-create at the same address with fresh state
    try state.putAccount(addr, backendTestAccount(1, 0, primitives.Hash.ZERO));
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(addr));
    try std.testing.expectEqual(@as(u64, 1), (try state.getAccount(addr)).nonce);
    // No code written yet: the old backend bytecode must not come back
    try std.testing.expectEqual(@as(usize, 0), (try state.getCode(addr)).len);
    try std.testing.expect(!try state.hasStorage(addr));

    try state.putStorage(addr, 2, 0x999);
    try state.putCode(addr, &.{0xfe});
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 1));
    try std.testing.expectEqual(@as(u256, 0x999), try state.getStorage(addr, 2));
    try std.testing.expectEqualSlices(u8, &.{0xfe}, try state.getCode(addr));
    try std.testing.expect(try state.hasStorage(addr));
    try std.testing.expectEqual(@as(usize, 0), memory.storage_reads);
    try std.testing.expectEqual(@as(usize, 0), memory.code_reads);

    // A persisting caller sees both the tombstone and the new writes
    try std.testing.expect(state.isAccountDeleted(addr));
    try std.testing.expectEqual(@as(usize, 1), state.account_cache.count());
}

test "JournaledState backend - deleteAccount without a backend drops overlay state and reverts" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    const addr = backendTestAddress(0xa7);

    try state.putAccount(addr, backendTestAccount(3, 30, primitives.Hash.ZERO));
    try state.putStorage(addr, 1, 11);
    try state.putCode(addr, &.{ 0x01, 0x02 });

    try state.checkpoint();
    try state.deleteAccount(addr);
    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(addr));
    try std.testing.expectEqual(@as(u64, 0), (try state.getAccount(addr)).nonce);
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 1));
    try std.testing.expectEqual(@as(usize, 0), (try state.getCode(addr)).len);

    state.revert();
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(addr));
    try std.testing.expectEqual(@as(u64, 3), (try state.getAccount(addr)).nonce);
    try std.testing.expectEqual(@as(u256, 11), try state.getStorage(addr, 1));
    try std.testing.expectEqualSlices(u8, &.{ 0x01, 0x02 }, try state.getCode(addr));

    // Without a checkpoint the delete is immediate and permanent
    try state.deleteAccount(addr);
    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(addr));
    try std.testing.expectEqual(@as(usize, 0), state.account_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.storage_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.contract_cache.count());
}

test "JournaledState backend - accountPresence distinguishes absent, empty, and non_empty" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const code_hash = try memory.putCode(&.{ 0x60, 0x00 });

    const disk_absent = backendTestAddress(0xc0);
    const disk_empty = backendTestAddress(0xc1);
    const disk_empty_code_hash = backendTestAddress(0xc2);
    const disk_nonce = backendTestAddress(0xc3);
    const disk_balance = backendTestAddress(0xc4);
    const disk_code = backendTestAddress(0xc5);
    try memory.putAccount(disk_empty, StateCache.AccountState.init());
    try memory.putAccount(disk_empty_code_hash, backendTestAccount(0, 0, primitives.State.EMPTY_CODE_HASH));
    try memory.putAccount(disk_nonce, backendTestAccount(1, 0, primitives.Hash.ZERO));
    try memory.putAccount(disk_balance, backendTestAccount(0, 1, primitives.Hash.ZERO));
    try memory.putAccount(disk_code, backendTestAccount(0, 0, code_hash));

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();

    // No backend, no overlay: everything is absent
    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(disk_empty));

    state.attachBackend(memory.backend());

    // Backend-only
    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(disk_absent));
    try std.testing.expectEqual(AccountPresence.empty, try state.accountPresence(disk_empty));
    try std.testing.expectEqual(AccountPresence.empty, try state.accountPresence(disk_empty_code_hash));
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(disk_nonce));
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(disk_balance));
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(disk_code));
    try expectOverlayUntouched(&state);

    try state.checkpoint();

    // Overlay account over an absent backend account
    try state.putAccount(disk_absent, StateCache.AccountState.init());
    try std.testing.expectEqual(AccountPresence.empty, try state.accountPresence(disk_absent));
    try state.putAccount(disk_absent, backendTestAccount(0, 1, primitives.Hash.ZERO));
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(disk_absent));

    // Overlay empties a non-empty backend account (pre-EIP-161 touch result)
    try state.putAccount(disk_nonce, StateCache.AccountState.init());
    try std.testing.expectEqual(AccountPresence.empty, try state.accountPresence(disk_nonce));

    // Overlay code alone makes an empty account non-empty
    try state.putCode(disk_empty, &.{0xfe});
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(disk_empty));
    // Overlay account with zero nonce/balance and overlay code
    try state.putAccount(disk_empty, StateCache.AccountState.init());
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(disk_empty));
    // Overlay code overwritten with empty bytes wins over the account's code hash
    try state.putAccount(disk_code, backendTestAccount(0, 0, code_hash));
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(disk_code));
    try state.putCode(disk_code, &.{});
    try std.testing.expectEqual(AccountPresence.empty, try state.accountPresence(disk_code));

    // Tombstone makes a non-empty backend account absent
    try state.deleteAccount(disk_balance);
    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(disk_balance));

    // Revert returns every address to its backend classification
    state.revert();
    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(disk_absent));
    try std.testing.expectEqual(AccountPresence.empty, try state.accountPresence(disk_empty));
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(disk_nonce));
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(disk_balance));
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(disk_code));
}

test "JournaledState backend - accountPresence sees backend code behind an unset overlay code hash" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const code = [_]u8{ 0x60, 0x00 };
    const contract = backendTestAddress(0xc6);
    try memory.putAccount(contract, backendTestAccount(0, 0, try memory.putCode(&code)));

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    // The write leaves the code hash unset, so the code still reads back.
    try state.putAccount(contract, StateCache.AccountState.init());
    try std.testing.expectEqualSlices(u8, &code, try state.getCode(contract));
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(contract));

    // Clearing the code, or deleting and recreating the account, does remove it.
    try state.checkpoint();
    try state.putCode(contract, &.{});
    try std.testing.expectEqual(AccountPresence.empty, try state.accountPresence(contract));
    state.revert();
    try state.deleteAccount(contract);
    try state.putAccount(contract, StateCache.AccountState.init());
    try std.testing.expectEqual(@as(usize, 0), (try state.getCode(contract)).len);
    try std.testing.expectEqual(AccountPresence.empty, try state.accountPresence(contract));
}

test "JournaledState backend - hasStorage covers overlay, backend, cleared storage, and tombstones" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const disk_only = backendTestAddress(0xd1);
    const overlay_only = backendTestAddress(0xd2);
    const none = backendTestAddress(0xd3);
    try memory.putStorage(disk_only, 7, 0x777);

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();

    // No backend: only the overlay counts
    try std.testing.expect(!try state.hasStorage(disk_only));

    state.attachBackend(memory.backend());

    // Disk-only slots count
    try std.testing.expect(try state.hasStorage(disk_only));
    try std.testing.expect(!try state.hasStorage(none));
    try std.testing.expectEqual(@as(usize, 2), memory.has_storage_reads);
    try expectOverlayUntouched(&state);

    // A nonzero overlay slot answers without asking the backend
    try state.putStorage(overlay_only, 1, 5);
    try std.testing.expect(try state.hasStorage(overlay_only));
    try std.testing.expectEqual(@as(usize, 2), memory.has_storage_reads);
    // A zero overlay slot is not storage; the backend decides
    try state.putStorage(none, 1, 0);
    try std.testing.expect(!try state.hasStorage(none));
    try std.testing.expectEqual(@as(usize, 3), memory.has_storage_reads);

    // markStorageCleared hides disk slots, and revert shows them again
    try state.checkpoint();
    try state.markStorageCleared(disk_only);
    try std.testing.expect(!try state.hasStorage(disk_only));
    try std.testing.expectEqual(@as(usize, 3), memory.has_storage_reads);
    // A write after the clear counts again
    try state.putStorage(disk_only, 8, 1);
    try std.testing.expect(try state.hasStorage(disk_only));
    state.revert();
    try std.testing.expect(try state.hasStorage(disk_only));

    // deleteAccount hides disk slots, and revert shows them again
    try state.checkpoint();
    try state.deleteAccount(disk_only);
    try state.deleteAccount(overlay_only);
    const reads = memory.has_storage_reads;
    try std.testing.expect(!try state.hasStorage(disk_only));
    try std.testing.expect(!try state.hasStorage(overlay_only));
    try std.testing.expectEqual(reads, memory.has_storage_reads);
    state.revert();
    try std.testing.expect(try state.hasStorage(disk_only));
    try std.testing.expect(try state.hasStorage(overlay_only));
}

test "JournaledState backend - resetOverlay drops overlay, read caches, and checkpoints but keeps the backend" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const disk = backendTestAddress(0xe1);
    const written = backendTestAddress(0xe2);
    const gone = backendTestAddress(0xe3);
    const bytecode = [_]u8{ 0x60, 0x05 };
    const code_hash = try memory.putCode(&bytecode);
    try memory.putAccount(disk, backendTestAccount(1, 100, code_hash));
    try memory.putStorage(disk, 1, 0x111);
    try memory.putAccount(gone, backendTestAccount(2, 200, primitives.Hash.ZERO));

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    // Fill every structure, with open checkpoints and live undo entries
    _ = try state.getAccount(disk);
    _ = try state.getStorage(disk, 1);
    _ = try state.getCode(disk);
    try state.checkpoint();
    try state.putAccount(written, backendTestAccount(9, 9, primitives.Hash.ZERO));
    try state.putStorage(written, 1, 1);
    try state.putCode(written, &.{ 0x01, 0x02, 0x03 });
    try state.checkpoint();
    try state.putCode(written, &.{0x04});
    try state.markStorageCleared(disk);
    try state.deleteAccount(gone);
    try state.deleteAccount(written);
    try std.testing.expectEqual(@as(usize, 2), state.account_cache.checkpoints.items.len);

    state.resetOverlay();

    try expectOverlayUntouched(&state);
    try std.testing.expectEqual(@as(usize, 0), state.account_cache.checkpoints.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.storage_cache.checkpoints.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.contract_cache.checkpoints.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.cleared_storage_accounts.checkpoints.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.deleted_accounts.checkpoints.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.read_account_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.read_storage_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.read_code_cache.count());

    // Backend stays attached: reads hit it again and see committed state
    try std.testing.expect(state.hasBackend());
    const account_reads = memory.account_reads;
    const storage_reads = memory.storage_reads;
    const code_reads = memory.code_reads;
    try std.testing.expectEqual(@as(u256, 100), (try state.getAccount(disk)).balance);
    try std.testing.expectEqual(@as(u256, 0x111), try state.getStorage(disk, 1));
    try std.testing.expectEqualSlices(u8, &bytecode, try state.getCode(disk));
    try std.testing.expectEqual(@as(u256, 200), (try state.getAccount(gone)).balance);
    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(written));
    try std.testing.expect(memory.account_reads > account_reads);
    try std.testing.expectEqual(storage_reads + 1, memory.storage_reads);
    try std.testing.expectEqual(code_reads + 1, memory.code_reads);

    // A revert after the reset has no checkpoint to pop and changes nothing
    state.revert();
    try std.testing.expectEqual(@as(u256, 100), (try state.getAccount(disk)).balance);

    // The overlay is fully usable again
    try state.checkpoint();
    try state.putStorage(disk, 1, 0x999);
    state.revert();
    try std.testing.expectEqual(@as(u256, 0x111), try state.getStorage(disk, 1));

    // Resetting an already clean overlay is a no-op
    state.resetOverlay();
    state.resetOverlay();
    try expectOverlayUntouched(&state);
}

test "JournaledState backend - dirty iterators yield exactly what was written" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const read_only = backendTestAddress(0xf1);
    const a = backendTestAddress(0xf2);
    const b = backendTestAddress(0xf3);
    const cleared = backendTestAddress(0xf4);
    const deleted = backendTestAddress(0xf5);
    const code_hash = try memory.putCode(&.{ 0x60, 0x06 });
    try memory.putAccount(read_only, backendTestAccount(1, 1, code_hash));
    try memory.putStorage(read_only, 1, 1);
    try memory.putAccount(deleted, backendTestAccount(1, 1, primitives.Hash.ZERO));
    try memory.putStorage(cleared, 1, 1);

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    // Reads of every kind, none of which may show up below
    _ = try state.getAccount(read_only);
    _ = try state.getStorage(read_only, 1);
    _ = try state.getCode(read_only);
    _ = try state.accountPresence(read_only);
    _ = try state.hasStorage(read_only);
    _ = try state.getAccount(a);
    _ = try state.getStorage(b, 3);

    // Writes
    try state.putAccount(a, backendTestAccount(1, 10, primitives.Hash.ZERO));
    try state.putStorage(a, 1, 11);
    try state.putStorage(a, 2, 0);
    try state.putStorage(b, 5, 55);
    try state.putCode(b, &.{ 0xb0, 0xb1 });
    try state.markStorageCleared(cleared);
    try state.deleteAccount(deleted);

    var account_count: usize = 0;
    var accounts = state.dirtyAccounts();
    while (accounts.next()) |entry| {
        account_count += 1;
        try std.testing.expectEqualSlices(u8, &a.bytes, &entry.key_ptr.bytes);
        try std.testing.expectEqual(@as(u256, 10), entry.value_ptr.balance);
    }
    try std.testing.expectEqual(@as(usize, 1), account_count);

    var slot_count: usize = 0;
    var slot_sum: u256 = 0;
    var saw_zero_write = false;
    var storage = state.dirtyStorage();
    while (storage.next()) |entry| {
        slot_count += 1;
        slot_sum += entry.value;
        if (std.mem.eql(u8, &entry.address.bytes, &a.bytes)) {
            try std.testing.expect(entry.slot == 1 or entry.slot == 2);
            if (entry.slot == 2) saw_zero_write = true;
        } else {
            try std.testing.expectEqualSlices(u8, &b.bytes, &entry.address.bytes);
            try std.testing.expectEqual(@as(u256, 5), entry.slot);
        }
    }
    // A write of zero is still a write the persisting caller must apply
    try std.testing.expectEqual(@as(usize, 3), slot_count);
    try std.testing.expectEqual(@as(u256, 66), slot_sum);
    try std.testing.expect(saw_zero_write);

    var code_count: usize = 0;
    var code = state.dirtyCode();
    while (code.next()) |entry| {
        code_count += 1;
        try std.testing.expectEqualSlices(u8, &b.bytes, &entry.key_ptr.bytes);
        try std.testing.expectEqualSlices(u8, &.{ 0xb0, 0xb1 }, entry.value_ptr.*);
    }
    try std.testing.expectEqual(@as(usize, 1), code_count);

    var cleared_it = state.clearedStorageAccounts();
    try std.testing.expectEqualSlices(u8, &cleared.bytes, &cleared_it.next().?.bytes);
    try std.testing.expect(cleared_it.next() == null);

    var deleted_it = state.deletedAccounts();
    try std.testing.expectEqualSlices(u8, &deleted.bytes, &deleted_it.next().?.bytes);
    try std.testing.expect(deleted_it.next() == null);
}

test "JournaledState backend - code is cached by hash and shared across addresses" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const a = backendTestAddress(0x71);
    const b = backendTestAddress(0x72);
    const empty_hash = backendTestAddress(0x73);
    const missing = backendTestAddress(0x74);
    const overlay_hash = backendTestAddress(0x75);
    const bytecode = [_]u8{ 0x60, 0x07, 0x60, 0x08 };
    const other = [_]u8{ 0x5f, 0x5f };
    const code_hash = try memory.putCode(&bytecode);
    const other_hash = try memory.putCode(&other);
    try memory.putAccount(a, backendTestAccount(1, 0, code_hash));
    try memory.putAccount(b, backendTestAccount(1, 0, code_hash));
    try memory.putAccount(empty_hash, backendTestAccount(1, 0, primitives.State.EMPTY_CODE_HASH));
    try memory.putAccount(missing, backendTestAccount(1, 0, @as([32]u8, @splat(0xee))));
    try memory.putAccount(overlay_hash, backendTestAccount(1, 0, code_hash));

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    // Two accounts with the same code hash share one backend read and one buffer
    const code_a = try state.getCode(a);
    const code_b = try state.getCode(b);
    try std.testing.expectEqualSlices(u8, &bytecode, code_a);
    try std.testing.expectEqual(code_a.ptr, code_b.ptr);
    try std.testing.expectEqual(@as(usize, 1), memory.code_reads);

    // The empty code hash never reaches the backend
    try std.testing.expectEqual(@as(usize, 0), (try state.getCode(empty_hash)).len);
    try std.testing.expectEqual(@as(usize, 1), memory.code_reads);

    // A hash the backend does not hold reads as empty code and is not cached
    try std.testing.expectEqual(@as(usize, 0), (try state.getCode(missing)).len);
    try std.testing.expectEqual(@as(usize, 2), memory.code_reads);
    try std.testing.expectEqual(@as(usize, 1), state.read_code_cache.count());

    // An overlay account's code hash selects the bytecode when no overlay code is set
    try state.putAccount(overlay_hash, backendTestAccount(2, 0, other_hash));
    try std.testing.expectEqualSlices(u8, &other, try state.getCode(overlay_hash));
    // An overlay account with an unset code hash defers to the backend account's hash
    try state.putAccount(overlay_hash, backendTestAccount(3, 0, primitives.Hash.ZERO));
    try std.testing.expectEqualSlices(u8, &bytecode, try state.getCode(overlay_hash));

    try std.testing.expectEqual(@as(usize, 0), state.contract_cache.count());
}

test "JournaledState backend - backend errors propagate and are not cached" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const addr = backendTestAddress(0x81);
    const bytecode = [_]u8{ 0x60, 0x09 };
    const code_hash = try memory.putCode(&bytecode);
    try memory.putAccount(addr, backendTestAccount(1, 100, code_hash));
    try memory.putStorage(addr, 1, 0x111);

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    for ([_]StateBackendMod.Error{ error.Io, error.Corrupt }) |err| {
        memory.fail_with = err;
        try std.testing.expectError(err, state.getAccount(addr));
        try std.testing.expectError(err, state.getAccountReadOnly(addr));
        try std.testing.expectError(err, state.getStorage(addr, 1));
        try std.testing.expectError(err, state.getStorageReadOnly(addr, 1));
        try std.testing.expectError(err, state.getCode(addr));
        try std.testing.expectError(err, state.getCodeReadOnly(addr));
        try std.testing.expectError(err, state.accountPresence(addr));
        try std.testing.expectError(err, state.hasStorage(addr));
    }
    try std.testing.expectEqual(@as(usize, 0), state.read_account_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.read_storage_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.read_code_cache.count());
    try expectOverlayUntouched(&state);

    // Code read fails after the account read succeeded: account stays cached, code does not
    memory.fail_with = null;
    _ = try state.getAccount(addr);
    memory.fail_with = error.Io;
    try std.testing.expectError(error.Io, state.getCode(addr));
    try std.testing.expectEqual(@as(usize, 0), state.read_code_cache.count());

    // The same reads succeed once the backend recovers
    memory.fail_with = null;
    try std.testing.expectEqual(@as(u256, 100), (try state.getAccount(addr)).balance);
    try std.testing.expectEqual(@as(u256, 0x111), try state.getStorage(addr, 1));
    try std.testing.expectEqualSlices(u8, &bytecode, try state.getCode(addr));
}

test "JournaledState backend - detach stops backend reads and keeps overlay writes and tombstones" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    var other = MemoryBackend.init(allocator);
    defer other.deinit();
    const addr = backendTestAddress(0x91);
    const written = backendTestAddress(0x92);
    const deleted = backendTestAddress(0x93);
    const bytecode = [_]u8{ 0x60, 0x0b };
    const code_hash = try memory.putCode(&bytecode);
    try memory.putAccount(addr, backendTestAccount(1, 100, code_hash));
    try memory.putStorage(addr, 1, 0x111);
    try memory.putAccount(deleted, backendTestAccount(1, 1, primitives.Hash.ZERO));
    try other.putAccount(addr, backendTestAccount(2, 222, primitives.Hash.ZERO));
    try other.putAccount(deleted, backendTestAccount(3, 3, primitives.Hash.ZERO));

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();

    // Detaching with nothing attached is a no-op
    state.detachBackend();
    try std.testing.expect(!state.hasBackend());

    state.attachBackend(memory.backend());
    _ = try state.getAccount(addr);
    _ = try state.getStorage(addr, 1);
    _ = try state.getCode(addr);
    try state.putAccount(written, backendTestAccount(5, 5, primitives.Hash.ZERO));
    try state.deleteAccount(deleted);

    state.detachBackend();
    try std.testing.expect(!state.hasBackend());
    try std.testing.expectEqual(@as(usize, 0), state.read_account_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.read_storage_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.read_code_cache.count());

    // Backend state is no longer visible; overlay writes and tombstones are
    try std.testing.expectEqual(@as(u256, 0), (try state.getAccount(addr)).balance);
    try std.testing.expectEqual(@as(u256, 0), try state.getStorage(addr, 1));
    try std.testing.expectEqual(@as(usize, 0), (try state.getCode(addr)).len);
    try std.testing.expect(!try state.hasStorage(addr));
    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(addr));
    try std.testing.expectEqual(@as(u256, 5), (try state.getAccount(written)).balance);
    try std.testing.expect(state.isAccountDeleted(deleted));

    // Attaching a different backend serves its state, not stale cached state,
    // and the tombstone still hides the address there
    state.attachBackend(memory.backend());
    _ = try state.getAccount(addr);
    state.attachBackend(other.backend());
    try std.testing.expectEqual(@as(u256, 222), (try state.getAccount(addr)).balance);
    try std.testing.expectEqual(@as(u256, 0), (try state.getAccount(deleted)).balance);
}

test "JournaledState backend - clearCaches drops tombstones and read caches" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;

    var memory = MemoryBackend.init(allocator);
    defer memory.deinit();
    const addr = backendTestAddress(0x94);
    const bytecode = [_]u8{ 0x60, 0x0c };
    const code_hash = try memory.putCode(&bytecode);
    try memory.putAccount(addr, backendTestAccount(1, 100, code_hash));

    var state = try JournaledState.init(allocator, null);
    defer state.deinit();
    state.attachBackend(memory.backend());

    _ = try state.getCode(addr);
    try state.deleteAccount(addr);
    try std.testing.expectEqual(@as(u256, 0), (try state.getAccount(addr)).balance);

    try state.clearCaches();
    try std.testing.expect(!state.isAccountDeleted(addr));
    try std.testing.expectEqual(@as(usize, 0), state.read_account_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.read_code_cache.count());
    try std.testing.expect(state.hasBackend());
    try std.testing.expectEqual(@as(u256, 100), (try state.getAccount(addr)).balance);
    try std.testing.expectEqualSlices(u8, &bytecode, try state.getCode(addr));
}

test "JournaledState backend - reads and deleteAccount are atomic and leak-free under OOM" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;

    var memory = MemoryBackend.init(std.testing.allocator);
    defer memory.deinit();
    const addr = backendTestAddress(0x61);
    const victim = backendTestAddress(0x62);
    const bytecode = @as([48]u8, @splat(0x5b));
    const code_hash = try memory.putCode(&bytecode);
    try memory.putAccount(addr, backendTestAccount(1, 100, code_hash));
    try memory.putStorage(addr, 1, 0x111);
    try memory.putAccount(victim, backendTestAccount(2, 200, code_hash));
    try memory.putStorage(victim, 1, 0x222);

    var saw_failure = false;
    var saw_success = false;
    var fail_index: usize = 0;
    while (fail_index < 48) : (fail_index += 1) {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{});
        const allocator = failing.allocator();

        var state = try JournaledState.init(allocator, null);
        defer state.deinit();
        state.attachBackend(memory.backend());

        // Overlay state for the victim, written under a checkpoint
        try state.checkpoint();
        try state.putAccount(victim, backendTestAccount(3, 300, code_hash));
        try state.putStorage(victim, 2, 0x333);
        try state.putCode(victim, &.{ 0x01, 0x02 });
        try state.checkpoint();
        // Drop spare undo capacity so each cache must reserve its own entry.
        state.account_cache.undo_log.shrinkAndFree(allocator, state.account_cache.undo_log.items.len);
        state.storage_cache.undo_log.shrinkAndFree(allocator, state.storage_cache.undo_log.items.len);
        state.contract_cache.undo_log.shrinkAndFree(allocator, state.contract_cache.undo_log.items.len);

        failing.fail_index = failing.alloc_index + fail_index;
        const result = blk: {
            _ = state.getAccount(addr) catch |err| break :blk err;
            _ = state.getStorage(addr, 1) catch |err| break :blk err;
            _ = state.getCode(addr) catch |err| break :blk err;
            state.deleteAccount(victim) catch |err| break :blk err;
            break :blk {};
        };
        failing.fail_index = std.math.maxInt(usize);

        if (result) |_| {
            saw_success = true;
            try std.testing.expect(state.isAccountDeleted(victim));
            try std.testing.expectEqual(@as(u256, 0), (try state.getAccount(victim)).balance);
        } else |err| {
            saw_failure = true;
            try std.testing.expectEqual(error.OutOfMemory, err);
            // A failed deleteAccount changed nothing
            try std.testing.expect(!state.isAccountDeleted(victim));
            try std.testing.expectEqual(@as(u256, 300), (try state.getAccount(victim)).balance);
            try std.testing.expectEqual(@as(u256, 0x333), try state.getStorage(victim, 2));
            try std.testing.expectEqualSlices(u8, &.{ 0x01, 0x02 }, try state.getCode(victim));
        }

        // Reads work after the failure, and no failed read dirtied the overlay
        try std.testing.expectEqual(@as(u256, 100), (try state.getAccount(addr)).balance);
        try std.testing.expectEqual(@as(u256, 0x111), try state.getStorage(addr, 1));
        try std.testing.expectEqualSlices(u8, &bytecode, try state.getCode(addr));
        try std.testing.expect(state.account_cache.get(addr) == null);
        try std.testing.expect(state.contract_cache.get(addr) == null);

        // Reverting both checkpoints restores the disk victim in every case
        state.revert();
        state.revert();
        try std.testing.expect(!state.isAccountDeleted(victim));
        try std.testing.expectEqual(@as(u256, 200), (try state.getAccount(victim)).balance);
        try std.testing.expectEqual(@as(u256, 0x222), try state.getStorage(victim, 1));
        try std.testing.expectEqualSlices(u8, &bytecode, try state.getCode(victim));

        // deinit under std.testing.allocator proves zero leaks
    }
    try std.testing.expect(saw_failure);
    try std.testing.expect(saw_success);
}

test "JournaledState backend - an unused backend build leaves default behavior unchanged" {
    // Runs in both -Dstate-backend modes: with nothing attached and nothing
    // deleted, reads fall straight through to the defaults.
    const allocator = std.testing.allocator;
    var state = try JournaledState.init(allocator, null);
    defer state.deinit();

    const addr = backendTestAddress(0x51);
    try std.testing.expect(!state.hasBackend());
    try std.testing.expect(!state.isAccountDeleted(addr));
    state.detachBackend();

    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(addr));
    try std.testing.expect(!try state.hasStorage(addr));

    try state.putAccount(addr, StateCache.AccountState.init());
    try std.testing.expectEqual(AccountPresence.empty, try state.accountPresence(addr));
    try state.putStorage(addr, 1, 0);
    try std.testing.expect(!try state.hasStorage(addr));
    try state.putStorage(addr, 2, 9);
    try std.testing.expect(try state.hasStorage(addr));
    try state.putCode(addr, &.{0x00});
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(addr));

    var slots: usize = 0;
    var storage = state.dirtyStorage();
    while (storage.next()) |_| slots += 1;
    try std.testing.expectEqual(@as(usize, 2), slots);

    try state.checkpoint();
    try state.markStorageCleared(addr);
    try std.testing.expect(!try state.hasStorage(addr));
    var cleared = state.clearedStorageAccounts();
    try std.testing.expect(cleared.next() != null);

    state.resetOverlay();
    try std.testing.expectEqual(@as(usize, 0), state.account_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.storage_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.contract_cache.count());
    try std.testing.expectEqual(@as(usize, 0), state.cleared_storage_accounts.count());
    try std.testing.expectEqual(@as(usize, 0), state.account_cache.checkpoints.items.len);
    try std.testing.expectEqual(@as(usize, 0), state.storage_cache.undo_log.items.len);
    try std.testing.expectEqual(AccountPresence.absent, try state.accountPresence(addr));
}

test "JournaledState - clearing code alone overrides a fork account code hash" {
    const allocator = std.testing.allocator;
    var fork = try ForkBackend.ForkBackend.init(allocator, "latest", .{});
    defer fork.deinit();
    var state = try JournaledState.init(allocator, &fork);
    defer state.deinit();
    const addr = Address{ .bytes = @splat(0x4a) };

    try std.testing.expectError(error.RpcPending, state.accountPresence(addr));
    const req = fork.nextRequest() orelse return error.TestUnexpectedResult;
    try fork.continueRequest(req.id,
        \\{"nonce":"0x0","balance":"0x0","codeHash":"0x1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef"}
    );
    try std.testing.expectEqual(AccountPresence.non_empty, try state.accountPresence(addr));
    try state.putCode(addr, &.{});
    try std.testing.expectEqual(AccountPresence.empty, try state.accountPresence(addr));
}

test "JournaledState - clearCaches is atomic under OOM and reverts" {
    var saw_failure = false;
    var saw_success = false;
    var budget: usize = 0;
    while (!saw_success) : (budget += 1) {
        try std.testing.expect(budget < 16);
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{});
        var state = try JournaledState.init(failing.allocator(), null);
        defer state.deinit();

        const kept = Address{ .bytes = @splat(0x41) };
        const other = Address{ .bytes = @splat(0x42) };
        const code = [_]u8{ 0x60, 0x2a };
        if (comptime state_backend_enabled) try state.deleteAccount(other);
        try state.markStorageCleared(other);
        try state.putAccount(kept, .{ .nonce = 5, .balance = 1, .code_hash = primitives.Hash.ZERO, .storage_root = primitives.Hash.ZERO });
        try state.putStorage(kept, 1, 100);
        try state.putCode(kept, &code);
        try state.checkpoint();

        failing.fail_index = failing.alloc_index + budget;
        failing.resize_fail_index = failing.resize_index;
        if (state.clearCaches()) |_| {
            saw_success = true;
            try std.testing.expectEqual(@as(usize, 0), state.account_cache.count());
            try std.testing.expectEqual(@as(usize, 0), state.storage_cache.count());
            try std.testing.expectEqual(@as(usize, 0), state.contract_cache.count());
            try std.testing.expect(!state.isStorageCleared(other));
            try std.testing.expect(!state.isAccountDeleted(other));
            state.revert();
        } else |err| {
            saw_failure = true;
            try std.testing.expectEqual(error.OutOfMemory, err);
        }
        failing.fail_index = std.math.maxInt(usize);
        failing.resize_fail_index = std.math.maxInt(usize);

        // A failed clear and a reverted clear both leave the original state.
        try std.testing.expectEqual(@as(u64, 5), (try state.getAccount(kept)).nonce);
        try std.testing.expectEqual(@as(u256, 100), try state.getStorage(kept, 1));
        try std.testing.expectEqualSlices(u8, &code, try state.getCode(kept));
        try std.testing.expect(state.isStorageCleared(other));
        try std.testing.expectEqual(state_backend_enabled, state.isAccountDeleted(other));
    }
    try std.testing.expect(saw_failure);
}

test "JournaledState - swapping backends drops cached storage roots" {
    if (comptime !state_backend_enabled) return error.SkipZigTest;
    const allocator = std.testing.allocator;
    const addr = Address{ .bytes = @splat(0x62) };
    var first = MemoryBackend.init(allocator);
    defer first.deinit();
    var second = MemoryBackend.init(allocator);
    defer second.deinit();
    var state = try JournaledState.init(allocator, null);
    defer state.deinit();

    state.attachBackend(first.backend());
    state.storage_cache.setCachedRoot(addr, @splat(0x11));
    state.attachBackend(second.backend());
    try std.testing.expect(state.storage_cache.getCachedRoot(addr) == null);

    state.storage_cache.setCachedRoot(addr, @splat(0x22));
    state.detachBackend();
    try std.testing.expect(state.storage_cache.getCachedRoot(addr) == null);

    // Without a backend there is nothing to detach.
    state.storage_cache.setCachedRoot(addr, @splat(0x33));
    state.detachBackend();
    try std.testing.expect(state.storage_cache.getCachedRoot(addr) != null);
}

test "JournaledState - reverting a storage clear or delete drops the cached root" {
    const allocator = std.testing.allocator;
    const addr = Address{ .bytes = @splat(0x61) };
    const stale: [32]u8 = @splat(0xee);
    const Invalidations = struct {
        count: usize = 0,
        fn onSlot(_: *anyopaque, _: Address, _: u256, _: u256) void {}
        fn onAddress(ctx: *anyopaque, _: Address) void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.count += 1;
        }
        fn onAll(_: *anyopaque) void {}
    };
    for ([_]bool{ false, true }) |delete| {
        if (delete and !state_backend_enabled) continue;
        var state = try JournaledState.init(allocator, null);
        defer state.deinit();
        var seen = Invalidations{};
        state.storage_cache.observer = .{
            .ctx = &seen,
            .onSlot = Invalidations.onSlot,
            .onInvalidateAddr = Invalidations.onAddress,
            .onInvalidateAll = Invalidations.onAll,
        };

        // The overlay holds no slots, so the storage undo log stays empty.
        try state.checkpoint();
        if (comptime state_backend_enabled) {
            if (delete) try state.deleteAccount(addr) else try state.markStorageCleared(addr);
        } else try state.markStorageCleared(addr);
        try std.testing.expectEqual(@as(usize, 0), state.storage_cache.undo_log.items.len);
        state.storage_cache.setCachedRoot(addr, stale);
        const before = seen.count;

        state.revert();
        try std.testing.expect(state.storage_cache.getCachedRoot(addr) == null);
        try std.testing.expect(seen.count > before);
    }
}
