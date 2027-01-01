import { ValidationError } from "../errors/index.js";
import { InvalidTrieKeyError } from "./errors.js";
import { keyToNibbles } from "./nibbles.js";
import { InsertAt } from "./put.js";

/**
 * Factory: create a putMany function with injected hashing.
 *
 * @param {import('./put.js').PutDeps} deps
 * @returns {(trie: import('./TrieType.js').Trie, entries: Iterable<readonly [key: Uint8Array, value: Uint8Array]>) => import('./TrieType.js').Trie}
 */
export function PutMany(deps) {
	const insertAt = InsertAt(deps);

	/**
	 * Insert many key-value pairs. Returns a new Trie (immutable).
	 *
	 * Gives the same trie as calling `put` for each entry in order, but copies
	 * the node table once per call instead of once per key.
	 *
	 * @param {import('./TrieType.js').Trie} trie
	 * @param {Iterable<readonly [key: Uint8Array, value: Uint8Array]>} entries
	 * @returns {import('./TrieType.js').Trie}
	 * @throws {InvalidTrieKeyError} If a key is not a Uint8Array
	 * @throws {ValidationError} If a value is not a Uint8Array
	 */
	return function putMany(trie, entries) {
		const nodes = new Map(trie.nodes);
		let root = trie.root;
		let index = 0;
		for (const [key, value] of entries) {
			if (!(key instanceof Uint8Array)) {
				throw new InvalidTrieKeyError(
					`Trie key at entry ${index} must be a Uint8Array`,
					{ value: key, context: { index } },
				);
			}
			if (!(value instanceof Uint8Array)) {
				throw new ValidationError(
					`Trie value at entry ${index} must be a Uint8Array`,
					{
						value,
						expected: "Uint8Array value",
						context: { index },
						docsPath: "/primitives/trie#insert-many-entries",
					},
				);
			}
			// Not value.slice(): on a Node.js Buffer that shares memory.
			const storedValue = new Uint8Array(value);
			root = insertAt(nodes, root, keyToNibbles(key), storedValue);
			index++;
		}
		return { nodes, root };
	};
}
