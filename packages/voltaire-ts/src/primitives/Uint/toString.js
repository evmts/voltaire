/**
 * Convert Uint256 to string representation
 *
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @since 0.0.0
 * @param {import('./Uint256Type.js').Uint256Type} uint - Uint256 value to convert
 * @param {number} [radix=10] - Base for string conversion (2, 10, 16, etc.)
 * @returns {string} String representation
 * @throws {RangeError} If radix is less than 2 or greater than 36
 * @example
 * ```javascript
 * import * as Uint256 from './primitives/Uint/index.js';
 * const value = Uint256.from(255n);
 * const dec = Uint256.toString(value, 10); // "255"
 * const hex = Uint256.toString(value, 16); // "ff"
 * ```
 */
// biome-ignore lint/suspicious/noShadowRestrictedNames: toString is the intended API name for this primitive
export function toString(uint, radix = 10) {
	return uint.toString(radix);
}
