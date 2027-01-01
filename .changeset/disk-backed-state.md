---
"@tevm/zig": minor
---

Add a read-only `StateBackend` so `StateManager` can serve committed state from a database, with journaled account deletion and iterators for persisting a block.

- Checkpoints use undo logs instead of copying every cache. The element types of the cache `checkpoints` fields changed.
- `BlockStore.canonical_chain` is no longer a `std.AutoHashMap`. Use its `put`, `remove`, `get`, `contains`, `count`, and `keyIterator` methods.
- Sequential `BlockStore.setCanonicalHead` calls take constant time.
