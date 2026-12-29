import { Keccak256 } from "./keccak256.js";

/**
 * Factory: Concatenate multiple hashes and hash the result
 *
 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
 * @param {Object} deps - Crypto dependencies
 * @param {(data: Uint8Array) => Uint8Array} deps.keccak256 - Keccak256 hash function
 * @returns {(...hashes: import('./HashType.js').HashType[]) => import('./HashType.js').HashType} Function that concatenates and hashes
 * @throws {Error} The returned function throws if deps.keccak256 throws. It passes the error through unchanged
 * @example
 * ```javascript
 * import { _ConcatFactory as Concat } from './primitives/Hash/index.js';
 * import { hash as keccak256 } from './crypto/Keccak256/hash.js';
 * const concatHashes = Concat({ keccak256 });
 * const combined = concatHashes(hash1, hash2);
 * ```
 */
export function Concat({ keccak256 }) {
	const hash = Keccak256({ keccak256 });

	/**
	 * Concatenate multiple hashes and hash the result
	 *
	 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
	 * @since 0.0.0
	 * @param {import('./HashType.js').HashType[]} hashes - Hashes to concatenate
	 * @returns {import('./HashType.js').HashType} Hash of concatenated hashes
	 * @throws {never}
	 * @example
	 * ```javascript
	 * import { _ConcatFactory as Concat } from './primitives/Hash/index.js';
	 * import { hash as keccak256 } from './crypto/Keccak256/hash.js';
	 * const concatHashes = Concat({ keccak256 });
	 * const combined = concatHashes(hash1, hash2);
	 * ```
	 */
	return function concat(...hashes) {
		const totalLength = hashes.reduce((sum, h) => sum + h.length, 0);
		const combined = new Uint8Array(totalLength);

		let offset = 0;
		for (const h of hashes) {
			combined.set(h, offset);
			offset += h.length;
		}

		return hash(combined);
	};
}
