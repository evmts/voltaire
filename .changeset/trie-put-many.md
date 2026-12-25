---
"@tevm/voltaire": minor
---

Add `Trie.putMany`, which inserts a list of entries with one copy of the node table instead of one copy per key. Building a trie with thousands of entries is much faster, and the result is the same as calling `Trie.put` for each entry.
