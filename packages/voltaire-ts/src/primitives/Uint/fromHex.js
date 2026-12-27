import { MAX } from "./constants.js";
import {
	UintInvalidHexError,
	UintNegativeError,
	UintOverflowError,
} from "./errors.js";

/**
 * Create Uint256 from hex string
 *
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @since 0.0.0
 * @param {string} hex - Hex string to convert
 * @returns {import('./Uint256Type.js').Uint256Type} Uint256 value
 * @throws {UintInvalidHexError} If hex string is invalid
 * @throws {UintNegativeError} If value is negative
 * @throws {UintOverflowError} If value exceeds maximum
 * @example
 * ```javascript
 * import * as Uint256 from './primitives/Uint/index.js';
 * const value = Uint256.fromHex("0xff");
 * const value2 = Uint256.fromHex("ff");
 * ```
 */
export function fromHex(hex) {
	if (typeof hex !== "string" || !/^(?:0[xX])?[0-9a-fA-F]+$/.test(hex)) {
		throw new UintInvalidHexError(`Invalid Uint256 hex string: ${hex}`, {
			value: hex,
		});
	}
	const normalized =
		hex.startsWith("0x") || hex.startsWith("0X") ? hex : `0x${hex}`;
	const value = BigInt(normalized);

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
