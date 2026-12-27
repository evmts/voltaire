import { MAX } from "./constants.js";
import {
	UintNegativeError,
	UintNotIntegerError,
	UintOverflowError,
} from "./errors.js";

/**
 * Create Uint256 from bigint
 *
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @since 0.0.0
 * @param {bigint} value - bigint to convert
 * @returns {import('./Uint256Type.js').Uint256Type} Uint256 value
 * @throws {UintNotIntegerError} If value is not a bigint
 * @throws {UintNegativeError} If value is negative
 * @throws {UintOverflowError} If value exceeds maximum
 * @example
 * ```javascript
 * import * as Uint256 from './primitives/Uint/index.js';
 * const value = Uint256.fromBigInt(100n);
 * ```
 */
export function fromBigInt(value) {
	if (typeof value !== "bigint") {
		throw new UintNotIntegerError(
			`Uint256.fromBigInt requires bigint, got ${typeof value}`,
			{ value },
		);
	}
	if (value < 0n) {
		throw new UintNegativeError(`Uint256 value cannot be negative: ${value}`, {
			value,
		});
	}

	if (value > MAX) {
		throw new UintOverflowError(`Uint256 value exceeds maximum: ${value}`, {
			value,
			max: MAX,
		});
	}

	return /** @type {import('./Uint256Type.js').Uint256Type} */ (value);
}
