/**
 * @typedef {{ hashNode: (node: import('./TrieType.js').TrieNode) => Uint8Array }} PutDeps
 */
/**
 * Factory: create the recursive insert that `put` and `putMany` share. It adds
 * the new nodes to `nodes` in place and returns the new subtree root.
 *
 * @param {PutDeps} deps
 * @returns {(nodes: Map<string, import('./TrieType.js').TrieNode>, nodeHash: Uint8Array | null, nibbles: Uint8Array, value: Uint8Array) => Uint8Array}
 */
export function InsertAt(deps: PutDeps): (nodes: Map<string, import("./TrieType.js").TrieNode>, nodeHash: Uint8Array | null, nibbles: Uint8Array, value: Uint8Array) => Uint8Array;
/**
 * Factory: create a put function with injected hashing.
 *
 * @param {PutDeps} deps
 * @returns {(trie: import('./TrieType.js').Trie, key: Uint8Array, value: Uint8Array) => import('./TrieType.js').Trie}
 */
export function Put(deps: PutDeps): (trie: import("./TrieType.js").Trie, key: Uint8Array, value: Uint8Array) => import("./TrieType.js").Trie;
export type PutDeps = {
    hashNode: (node: import("./TrieType.js").TrieNode) => Uint8Array;
};
//# sourceMappingURL=put.d.ts.map