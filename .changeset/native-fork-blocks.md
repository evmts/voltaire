---
"@tevm/voltaire": patch
---

Fix fork-mode `Blockchain` and `StateManager` reads

- Blocks read from a fork now include `withdrawalsRoot`, `blobGasUsed`, `excessBlobGas`, `parentBeaconBlockRoot` and `withdrawals`, plus the new `requestsHash` and `blockAccessListHash` fields. They were previously always empty.
- A failed RPC call no longer makes every later read of the same block, account or code fail.
- When several reads run at once, a failed RPC call rejects only the reads that needed it. Queued calls run one at a time, and a read settles, or fails, once the queue is empty.
- `RpcClient` implementations can return typed blocks with bigint quantities.
- `setBalance` and `setNonce` load a fork account before writing to it. They previously failed with an out-of-memory error unless the account had already been read.
- Calls made after `destroy()`, and reads in flight when it runs, now throw instead of using freed native memory.
- The state manager C API returns its invalid-input error for NULL arguments in release builds instead of crashing.
- Fetching a side block by hash no longer changes which block `getBlockByNumber` returns.
