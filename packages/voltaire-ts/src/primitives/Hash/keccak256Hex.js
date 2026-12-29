import { InvalidFormatError } from "../errors/index.js";
import { parseHexByte } from "../Hex/parseHexByte.js";
import { Keccak256 } from "./keccak256.js";

/**
 * Factory: Hash hex string with Keccak-256
 *
 * The returned function does not reject non-hex characters. Validate untrusted
 * input before you call it.
 *
 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
 * @param {Object} deps - Crypto dependencies
 * @param {(data: Uint8Array) => Uint8Array} deps.keccak256 - Keccak256 hash function
 * @returns {(hex: string) => import('./HashType.js').HashType} Function that hashes hex strings
 * @throws {InvalidFormatError} The returned function throws if the hex string has odd length
 * @throws {Error} The returned function throws if deps.keccak256 throws. It passes the error through unchanged
 * @example
 * ```javascript
 * import { _Keccak256HexFactory as Keccak256Hex } from './primitives/Hash/index.js';
 * import { hash as keccak256 } from './crypto/Keccak256/hash.js';
 * const hashHex = Keccak256Hex({ keccak256 });
 * const result = hashHex('0x1234');
 * ```
 */
export function Keccak256Hex({ keccak256 }) {
	const hash = Keccak256({ keccak256 });

	/**
	 * Hash hex string with Keccak-256
	 *
	 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
	 * @since 0.0.0
	 * @param {string} hex - Hex string to hash (with or without 0x prefix)
	 * @returns {import('./HashType.js').HashType} 32-byte hash
	 * @throws {InvalidFormatError} If hex string has odd length
	 * @example
	 * ```javascript
	 * import { _Keccak256HexFactory as Keccak256Hex } from './primitives/Hash/index.js';
	 * import { hash as keccak256 } from './crypto/Keccak256/hash.js';
	 * const hashHex = Keccak256Hex({ keccak256 });
	 * const result = hashHex('0x1234...');
	 * ```
	 */
	return function keccak256Hex(hex) {
		const normalized = hex.startsWith("0x") ? hex.slice(2) : hex;
		if (normalized.length % 2 !== 0) {
			throw new InvalidFormatError("Hex string must have even length", {
				code: -32602,
				value: hex,
				expected: "even-length hex string",
				context: { length: normalized.length },
				docsPath: "/primitives/hash",
			});
		}
		const bytes = new Uint8Array(normalized.length / 2);
		for (let i = 0; i < bytes.length; i++) {
			bytes[i] = parseHexByte(normalized, i * 2);
		}
		return hash(bytes);
	};
}
