---
"@tevm/zig": minor
"@tevm/voltaire": minor
---

Report allocation failure when clearing or deleting checkpointed state instead of aborting the process.

- Zig: `AccountCache`, `StorageCache`, and `ContractCache` return errors from `delete`, `deleteAccount`, and `clear`, as does `ClearedStorageCache.clear`. `StateManager.clearCaches` and `JournaledState.clearCaches` now return errors too. A failed call changes nothing. Use the `ensure…Capacity` and `…AssumeCapacity` pairs to combine several removals atomically.
- C: `state_manager_clear_caches` returns a status code instead of `void`.
- TypeScript: `StateManager.clearCaches` throws when the native call fails. FFI bindings must declare `state_manager_clear_caches` as returning a 32-bit integer.
