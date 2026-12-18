import { MAX, ZERO } from "./constants.js";

/**
 * Left shift
 *
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @since 0.0.0
 * @param {import('./Uint256Type.js').Uint256Type} uint - Value to shift
 * @param {import('./Uint256Type.js').Uint256Type} bits - Number of bits to shift
 * @returns {import('./Uint256Type.js').Uint256Type} uint << bits (mod 2^256)
 * @throws {never}
 * @example
 * ```javascript
 * import * as Uint256 from './primitives/Uint/index.js';
 * const a = Uint256.from(1n);
 * const b = Uint256.from(8n);
 * const result = Uint256.shiftLeft(a, b); // 256n
 * ```
 */
export function shiftLeft(uint, bits) {
	if (bits >= 256n) return ZERO;
	const shifted = uint << bits;
	return /** @type {import('./Uint256Type.js').Uint256Type} */ (shifted & MAX);
}
