/**
 * Bitwise OR operation
 *
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @since 0.0.0
 * @param {import('./Uint256Type.js').Uint256Type} uint - First operand
 * @param {import('./Uint256Type.js').Uint256Type} b - Second operand
 * @returns {import('./Uint256Type.js').Uint256Type} uint | b
 * @throws {never}
 * @example
 * ```javascript
 * import * as Uint256 from './primitives/Uint/index.js';
 * const a = Uint256.from(0xf0n);
 * const b = Uint256.from(0x0fn);
 * const result = Uint256.bitwiseOr(a, b); // 0xff
 * ```
 */
export function bitwiseOr(uint, b) {
	return /** @type {import('./Uint256Type.js').Uint256Type} */ (uint | b);
}
