/**
 * Factory: Hash data with Keccak-256
 *
 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
 * @param {Object} deps - Crypto dependencies
 * @param {(data: Uint8Array) => Uint8Array} deps.keccak256 - Keccak256 hash function
 * @returns {(data: Uint8Array) => import('./HashType.js').HashType} Function that hashes data
 * @throws {Error} The returned function throws if deps.keccak256 throws. It passes the error through unchanged
 * @example
 * ```javascript
 * import { _Keccak256Factory as Keccak256 } from './primitives/Hash/index.js';
 * import { hash as keccak256 } from './crypto/Keccak256/hash.js';
 * const hashData = Keccak256({ keccak256 });
 * const hash = hashData(new Uint8Array([1, 2, 3]));
 * ```
 */
export function Keccak256({ keccak256 }) {
	/**
	 * Hash data with Keccak-256
	 *
	 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
	 * @since 0.0.0
	 * @param {Uint8Array} data - Data to hash
	 * @returns {import('./HashType.js').HashType} 32-byte hash
	 * @throws {never}
	 * @example
	 * ```javascript
	 * import { _Keccak256Factory as Keccak256 } from './primitives/Hash/index.js';
	 * import { hash as keccak256 } from './crypto/Keccak256/hash.js';
	 * const hashData = Keccak256({ keccak256 });
	 * const hash = hashData(data);
	 * ```
	 */
	return function hash(data) {
		return /** @type {import('./HashType.js').HashType} */ (keccak256(data));
	};
}
