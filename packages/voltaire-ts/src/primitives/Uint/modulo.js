import { UintDivisionByZeroError } from "./errors.js";

/**
 * Modulo operation
 *
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @since 0.0.0
 * @param {import('./Uint256Type.js').Uint256Type} uint - Dividend
 * @param {import('./Uint256Type.js').Uint256Type} b - Divisor
 * @returns {import('./Uint256Type.js').Uint256Type} Remainder (uint % b)
 * @throws {UintDivisionByZeroError} If divisor is zero
 * @example
 * ```javascript
 * import * as Uint256 from './primitives/Uint/index.js';
 * const a = Uint256.from(100n);
 * const b = Uint256.from(30n);
 * const remainder = Uint256.modulo(a, b); // 10n
 * ```
 */
export function modulo(uint, b) {
	if (b === 0n) {
		throw new UintDivisionByZeroError("Modulo by zero", { dividend: uint });
	}
	return /** @type {import('./Uint256Type.js').Uint256Type} */ (uint % b);
}
