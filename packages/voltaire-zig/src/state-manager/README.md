# State manager

## Native synchronous forks

`ForkBackend.sync_resolver` optionally supplies a context and callback that drains
`nextRequest()` with `continueRequest()` responses. The callback runs after a
cache miss queues a request, and must populate the requested value before it
returns. Native embedders install it only once their context has a stable address.
Without this callback, reads still return `RpcPending` for async/WASM hosts.
ZEVM installs its existing HTTP resolver here so interpreter and RPC state reads
use the same Voltaire cache and proof parsing.

## Persistent state backend

`StateBackend` is a read-only vtable (`getAccount`, `getStorage`, `getCode`,
`hasStorage`) over committed state that lives outside the overlay, typically a
disk database. Attach one with `JournaledState.attachBackend` or
`StateManager.attachBackend`. The caller owns the backend and keeps it alive
until `detachBackend` or `deinit`.

Reads are not writes. An overlay miss reads the backend through per-block read
caches that never enter `account_cache`, `storage_cache`, `contract_cache`, or
any undo log:

```
getAccount:  account_cache  -> deleted -> read cache -> backend -> fork_backend -> empty
getStorage:  storage_cache  -> cleared -> deleted -> read cache -> backend (authoritative)
getCode:     contract_cache -> deleted -> read cache (by code hash) -> backend -> fork_backend -> empty
```

`deleteAccount` drops the overlay account, code, and storage and records a
journaled tombstone, so the backend account does not come back. `revert` removes
the tombstone, `commit` keeps it. `accountPresence` reports `absent`, `empty`,
or `non_empty`. `hasStorage` answers the EIP-7610 check across overlay, cleared
storage, tombstones, and the backend.

To persist a block, apply `deletedAccounts()`, `clearedStorageAccounts()`,
`dirtyAccounts()`, `dirtyStorage()`, and `dirtyCode()` to the database in that
order, then call `resetOverlay()`. Without a fork backend these iterators yield
only what was written. With one, they also yield accounts, slots, and code that
were read from the fork. A backend answers every storage read, so a contract that
exists only on the fork would be persisted with its code and without its storage.
Do not attach both to a state you persist.

`setCode` does not change the account's `code_hash`, so hash each `dirtyCode()`
entry and store that hash with its account. Otherwise the code is unreachable
after the reset.

Build with `-Dstate-backend=false` to compile the backend out: the backend
fields become `void`, every backend branch is comptime-dead, and
`attachBackend`, `deleteAccount`, and `deletedAccounts` become compile errors.
`state_manager_wasm.wasm` is then byte-identical to a build without this feature.
