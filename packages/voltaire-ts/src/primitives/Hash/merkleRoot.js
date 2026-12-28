import { Keccak256 } from "./keccak256.js";

/**
 * Hash pairs of nodes for one level of a Merkle tree.
 * @param {import('./HashType.js').HashType[]} level
 * @param {(data: Uint8Array) => import('./HashType.js').HashType} hash
 * @param {Uint8Array} combined64
 * @returns {import('./HashType.js').HashType[]}
 */
function hashMerkleLevel(level, hash, combined64) {
	/** @type {import('./HashType.js').HashType[]} */
	const nextLevel = [];
	for (let i = 0; i < level.length; i += 2) {
		const left = level[i];
		const right = level[i + 1];
		if (!left) break;
		if (!right) {
			nextLevel.push(left);
		} else if (left.length === 32 && right.length === 32) {
			combined64.set(left, 0);
			combined64.set(right, 32);
			nextLevel.push(hash(combined64));
		} else {
			const combined = new Uint8Array(left.length + right.length);
			combined.set(left, 0);
			combined.set(right, left.length);
			nextLevel.push(hash(combined));
		}
	}
	return nextLevel;
}

/**
 * Factory: Calculate Merkle root of hash array
 *
 * The returned function gives 32 zero bytes for an empty array and the hash
 * itself for a single hash. An unpaired node moves up a level without hashing.
 *
 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
 * @param {Object} deps - Crypto dependencies
 * @param {(data: Uint8Array) => Uint8Array} deps.keccak256 - Keccak256 hash function
 * @returns {(hashes: import('./HashType.js').HashType[]) => import('./HashType.js').HashType} Function that calculates Merkle root
 * @throws {Error} The returned function throws if deps.keccak256 throws. It passes the error through unchanged
 * @example
 * ```javascript
 * import { _MerkleRootFactory as MerkleRoot } from './primitives/Hash/index.js';
 * import { hash as keccak256 } from './crypto/Keccak256/hash.js';
 * const getMerkleRoot = MerkleRoot({ keccak256 });
 * const root = getMerkleRoot([hash1, hash2, hash3]);
 * ```
 */
export function MerkleRoot({ keccak256 }) {
	const hash = Keccak256({ keccak256 });

	/**
	 * Calculate Merkle root of hash array
	 * Uses keccak256 for parent node hashing
	 *
	 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
	 * @since 0.0.0
	 * @param {import('./HashType.js').HashType[]} hashes - Array of hashes (leaf nodes)
	 * @returns {import('./HashType.js').HashType} Merkle root hash
	 * @throws {never}
	 * @example
	 * ```javascript
	 * import { _MerkleRootFactory as MerkleRoot } from './primitives/Hash/index.js';
	 * import { hash as keccak256 } from './crypto/Keccak256/hash.js';
	 * const getMerkleRoot = MerkleRoot({ keccak256 });
	 * const root = getMerkleRoot([hash1, hash2, hash3]);
	 * ```
	 */
	return function merkleRoot(hashes) {
		if (hashes.length === 0) {
			return /** @type {import('./HashType.js').HashType} */ (
				new Uint8Array(32)
			);
		}
		if (hashes.length === 1) {
			return (
				hashes[0] ??
				/** @type {import('./HashType.js').HashType} */ (new Uint8Array(32))
			);
		}

		// Work with a copy to avoid mutating input; reuse a 64-byte scratch buffer
		let currentLevel = [...hashes];
		const combined64 = new Uint8Array(64);
		while (currentLevel.length > 1) {
			currentLevel = hashMerkleLevel(currentLevel, hash, combined64);
		}

		return (
			currentLevel[0] ??
			/** @type {import('./HashType.js').HashType} */ (new Uint8Array(32))
		);
	};
}
