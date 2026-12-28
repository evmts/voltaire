import { MAGIC_BYTE } from "./constants.js";

/**
 * Factory: Calculate signing hash for authorization
 *
 * The hash is keccak256(0x05 || rlp([chainId, address, nonce])).
 *
 * @see https://voltaire.tevm.sh/primitives/authorization for Authorization documentation
 * @param {Object} deps - Crypto dependencies
 * @param {(data: Uint8Array) => Uint8Array} deps.keccak256 - Keccak256 hash function
 * @param {(data: Array<Uint8Array>) => Uint8Array} deps.rlpEncode - RLP encode function
 * @returns {(unsigned: {chainId: bigint, address: import("../Address/AddressType.js").AddressType, nonce: bigint}) => import("../Hash/HashType.js").HashType} Function that hashes unsigned authorization
 * @throws {Error} The returned function throws if a crypto dependency throws. It passes the error through unchanged
 * @example
 * ```javascript
 * import { Hash } from './primitives/Authorization/index.js';
 * import { encode as rlpEncode } from './primitives/Rlp/encode.js';
 * import { hash as keccak256 } from './crypto/Keccak256/hash.js';
 * const hash = Hash({ keccak256, rlpEncode });
 * const signingHash = hash({ chainId: 1n, address, nonce: 0n });
 * ```
 */
export function Hash({ keccak256, rlpEncode }) {
	return function hash(unsigned) {
		// Helper to encode bigint compact (remove leading zeros)
		/**
		 * @param {bigint} value
		 * @returns {Uint8Array}
		 */
		function encodeBigintCompact(value) {
			if (value === 0n) return new Uint8Array(0);
			let byteLength = 0;
			let temp = value;
			while (temp > 0n) {
				byteLength++;
				temp >>= 8n;
			}
			const bytes = new Uint8Array(byteLength);
			let val = value;
			for (let i = byteLength - 1; i >= 0; i--) {
				bytes[i] = Number(val & 0xffn);
				val >>= 8n;
			}
			return bytes;
		}

		// RLP encode [chainId, address, nonce]
		const fields = [
			encodeBigintCompact(unsigned.chainId),
			unsigned.address,
			encodeBigintCompact(unsigned.nonce),
		];
		const rlpEncoded = rlpEncode(fields);

		// Prepend MAGIC_BYTE (0x05)
		const data = new Uint8Array(1 + rlpEncoded.length);
		data[0] = MAGIC_BYTE;
		data.set(rlpEncoded, 1);

		// keccak256 hash
		return /** @type {import("../Hash/HashType.js").HashType} */ (
			keccak256(data)
		);
	};
}
