/**
 * Bitwise AND operation
 *
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @since 0.0.0
 * @param {import('./Uint256Type.js').Uint256Type} uint - First operand
 * @param {import('./Uint256Type.js').Uint256Type} b - Second operand
 * @returns {import('./Uint256Type.js').Uint256Type} uint & b
 * @throws {never}
 * @example
 * ```javascript
 * import * as Uint256 from './primitives/Uint/index.js';
 * const a = Uint256.from(0xffn);
 * const b = Uint256.from(0x0fn);
 * const result = Uint256.bitwiseAnd(a, b); // 0x0f
 * ```
 */
export function bitwiseAnd(uint, b) {
	return /** @type {import('./Uint256Type.js').Uint256Type} */ (uint & b);
}
