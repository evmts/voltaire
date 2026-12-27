import { UintDivisionByZeroError } from "./errors.js";

/**
 * Divide Uint256 value
 *
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @since 0.0.0
 * @param {import('./Uint256Type.js').Uint256Type} uint - Dividend
 * @param {import('./Uint256Type.js').Uint256Type} b - Divisor
 * @returns {import('./Uint256Type.js').Uint256Type} Quotient (uint / b), floor division
 * @throws {UintDivisionByZeroError} If divisor is zero
 * @example
 * ```javascript
 * import * as Uint256 from './primitives/Uint/index.js';
 * const a = Uint256.from(100n);
 * const b = Uint256.from(10n);
 * const quotient = Uint256.dividedBy(a, b); // 10n
 * ```
 */
export function dividedBy(uint, b) {
	if (b === 0n) {
		throw new UintDivisionByZeroError("Division by zero", { dividend: uint });
	}
	return /** @type {import('./Uint256Type.js').Uint256Type} */ (uint / b);
}
