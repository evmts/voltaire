/**
 * Check if a public key is in compressed format
 *
 * Returns true for 33 bytes with 0x02/0x03 prefix, false otherwise
 *
 * @see https://voltaire.tevm.sh/primitives/public-key for PublicKey documentation
 * @param {Uint8Array} bytes - Public key bytes
 * @returns {boolean} True if compressed format
 * @throws {never}
 *
 * @example
 * ```javascript
 * import * as PublicKey from './primitives/PublicKey/index.js';
 * const isCompressed = PublicKey._isCompressed(bytes);
 * ```
 */
export function isCompressed(bytes) {
	if (bytes.length !== 33) {
		return false;
	}
	return bytes[0] === 0x02 || bytes[0] === 0x03;
}
