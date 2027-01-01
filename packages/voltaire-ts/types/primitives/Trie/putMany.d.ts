/**
 * Factory: create a putMany function with injected hashing.
 *
 * @param {import('./put.js').PutDeps} deps
 * @returns {(trie: import('./TrieType.js').Trie, entries: Iterable<readonly [key: Uint8Array, value: Uint8Array]>) => import('./TrieType.js').Trie}
 */
export function PutMany(deps: import("./put.js").PutDeps): (trie: import("./TrieType.js").Trie, entries: Iterable<readonly [key: Uint8Array, value: Uint8Array]>) => import("./TrieType.js").Trie;
//# sourceMappingURL=putMany.d.ts.map