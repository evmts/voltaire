//! State Manager - Fork-capable state with overlay journaling
//!
//! This module provides state management for the Ethereum dev node with:
//! - Fork-capable state fetching from remote chains
//! - Dual-cache strategy (normal + fork)
//! - Checkpoint/revert/commit journaling
//! - Snapshot support for testing
//!
//! ## Components
//! - StateCache: Per-type caching (accounts, storage, contracts) with journaling
//! - ForkBackend: Remote state fetcher with async request/continue bridge
//! - StateBackend: Read-only persistent (disk-backed) state source vtable
//! - JournaledState: Dual-cache orchestrator
//! - StateManager: Main public API
//! - ReceiptManager: Receipt store indexed by block and tx hash, with log filtering
//!
//! ## Usage
//! ```zig
//! const state_manager = @import("state-manager");
//!
//! var manager = try state_manager.StateManager.init(allocator, null);
//! defer manager.deinit();
//!
//! const balance = try manager.getBalance(address);
//! try manager.setBalance(address, new_balance);
//!
//! // Checkpoint/revert
//! try manager.checkpoint();
//! try manager.setBalance(address, balance + 1000);
//! manager.revert(); // Rolls back to checkpoint
//! ```

const StateCache = @import("StateCache.zig");
const ForkBackendMod = @import("ForkBackend.zig");
const StateBackendMod = @import("StateBackend.zig");
const JournaledStateMod = @import("JournaledState.zig");
const StateManagerMod = @import("StateManager.zig");
const ReceiptManagerMod = @import("ReceiptManager.zig");

// Re-export StateCache types
pub const AccountCache = StateCache.AccountCache;
pub const StorageCache = StateCache.StorageCache;
pub const ContractCache = StateCache.ContractCache;
pub const ClearedStorageCache = StateCache.ClearedStorageCache;
pub const AccountState = StateCache.AccountState;
pub const StorageKey = StateCache.StorageKey;
pub const StorageObserver = StateCache.StorageObserver;

// Re-export ForkBackend
pub const ForkBackend = ForkBackendMod.ForkBackend;
pub const CacheConfig = ForkBackendMod.CacheConfig;
pub const Transport = ForkBackendMod.Transport;
pub const RpcClient = ForkBackendMod.RpcClient;

// Re-export StateBackend
pub const StateBackend = StateBackendMod.StateBackend;
pub const StateBackendError = StateBackendMod.Error;
pub const AccountPresence = StateBackendMod.AccountPresence;
pub const MemoryStateBackend = StateBackendMod.MemoryBackend;
/// Whether StateBackend support is compiled in (`-Dstate-backend`).
pub const state_backend_enabled = JournaledStateMod.state_backend_enabled;

// Re-export JournaledState
pub const JournaledState = JournaledStateMod.JournaledState;
pub const DirtyStorageEntry = JournaledStateMod.DirtyStorageEntry;
pub const DirtyStorageIterator = JournaledStateMod.DirtyStorageIterator;

// Re-export StateManager
pub const StateManager = StateManagerMod.StateManager;

// Re-export ReceiptManager
pub const ReceiptManager = ReceiptManagerMod.ReceiptManager;
pub const StoredReceipt = ReceiptManagerMod.StoredReceipt;
pub const StoredLog = ReceiptManagerMod.StoredLog;
pub const ReceiptLookup = ReceiptManagerMod.ReceiptLookup;
pub const LogFilter = ReceiptManagerMod.LogFilter;

test {
    // Run all tests in submodules
    _ = StateCache;
    _ = ForkBackendMod;
    _ = StateBackendMod;
    _ = JournaledStateMod;
    _ = StateManagerMod;
    _ = ReceiptManagerMod;
    _ = @import("state_backend_parity_test.zig");
}
