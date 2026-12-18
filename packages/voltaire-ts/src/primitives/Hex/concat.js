import { fromBytes } from "./fromBytes.js";
import { toBytes } from "./toBytes.js";

/**
 * Concatenate multiple hex strings
 *
 * @see https://voltaire.tevm.sh/primitives/hex for Hex documentation
 * @since 0.0.0
 * @param {string[] | string} hexesOrFirst - Array of hex strings, or first hex string
 * @param {...string} rest - Additional hex strings (if first arg is not an array)
 * @returns {string} Concatenated hex string
 * @throws {never}
 * @example
 * ```javascript
 * import * as Hex from './primitives/Hex/index.js';
 * // Variadic form
 * Hex.concat('0x12', '0x34', '0x56'); // '0x123456'
 * // Array form
 * Hex.concat(['0x12', '0x34', '0x56']); // '0x123456'
 * ```
 */
export function concat(hexesOrFirst, ...rest) {
	// Support both array and variadic forms
	const hexes = Array.isArray(hexesOrFirst)
		? hexesOrFirst
		: [hexesOrFirst, ...rest];

	const chunks = new Array(hexes.length);
	let totalLen = 0;
	for (let i = 0; i < hexes.length; i++) {
		const bytes = toBytes(
			/** @type {import('./HexType.js').HexType} */ (hexes[i]),
		);
		chunks[i] = bytes;
		totalLen += bytes.length;
	}
	const combined = new Uint8Array(totalLen);
	let offset = 0;
	for (let i = 0; i < chunks.length; i++) {
		combined.set(chunks[i], offset);
		offset += chunks[i].length;
	}
	return /** @type {import('./HexType.js').HexType} */ (fromBytes(combined));
}
