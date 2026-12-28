import { RlpDecodingError } from "./RlpError.js";

/**
 * Encodes a length value as big-endian bytes (no leading zeros)
 * @internal
 *
 * @see https://voltaire.tevm.sh/primitives/rlp for RLP documentation
 * @param {number} length - Length to encode (non-negative integer)
 * @returns {Uint8Array} Minimal big-endian bytes, empty when length is 0
 * @throws {never}
 * @example
 * ```javascript
 * import { encodeLengthValue } from './primitives/Rlp/utils.js';
 * encodeLengthValue(1024); // => Uint8Array([0x04, 0x00])
 * encodeLengthValue(0); // => Uint8Array([])
 * ```
 */
export function encodeLengthValue(length) {
	if (length === 0) {
		return new Uint8Array(0);
	}

	// Calculate number of bytes needed
	let temp = length;
	let byteCount = 0;
	while (temp > 0) {
		byteCount++;
		temp = Math.floor(temp / 256);
	}

	// Encode as big-endian
	const result = new Uint8Array(byteCount);
	let len = length;
	for (let i = byteCount - 1; i >= 0; i--) {
		result[i] = len & 0xff;
		len = Math.floor(len / 256);
	}

	return result;
}

/**
 * Decodes a big-endian length value
 * @internal
 *
 * @see https://voltaire.tevm.sh/primitives/rlp for RLP documentation
 * @param {Uint8Array} bytes - Big-endian length bytes
 * @returns {number} Decoded length, 0 when bytes is empty
 * @throws {RlpDecodingError} If the first byte is zero
 * @example
 * ```javascript
 * import { decodeLengthValue } from './primitives/Rlp/utils.js';
 * decodeLengthValue(new Uint8Array([0x04, 0x00])); // => 1024
 * ```
 */
export function decodeLengthValue(bytes) {
	if (bytes.length === 0) {
		return 0;
	}

	// Check for leading zeros
	if (bytes[0] === 0) {
		throw new RlpDecodingError("Length encoding has leading zeros", {
			code: "RLP_LEADING_ZEROS",
		});
	}

	// Decode big-endian
	let result = 0;
	for (let i = 0; i < bytes.length; i++) {
		const byte = bytes[i];
		if (byte !== undefined) {
			result = result * 256 + byte;
		}
	}

	return result;
}
