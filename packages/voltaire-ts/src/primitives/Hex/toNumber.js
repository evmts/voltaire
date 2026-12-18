import { InvalidFormatError, InvalidRangeError } from "../errors/index.js";

const HEX_DIGITS_REGEX = /^[0-9a-fA-F]+$/;

/**
 * Convert hex to number
 *
 * @see https://voltaire.tevm.sh/primitives/hex for Hex documentation
 * @since 0.0.0
 * @param {import('./HexType.js').HexType} hex - Hex string to convert
 * @returns {number} Number value
 * @throws {InvalidFormatError} If hex has invalid format or non-hex characters
 * @throws {InvalidRangeError} If hex is empty or represents value larger than MAX_SAFE_INTEGER
 * @example
 * ```javascript
 * import * as Hex from './primitives/Hex/index.js';
 * const hex = Hex.from('0xff');
 * const num = Hex.toNumber(hex); // 255
 * ```
 */
export function toNumber(hex) {
	if (typeof hex !== "string" || !hex.startsWith("0x")) {
		throw new InvalidFormatError("Invalid hex format: missing 0x prefix", {
			code: "HEX_MISSING_PREFIX",
			value: hex,
			expected: "0x-prefixed hex string",
			docsPath: "/primitives/hex#error-handling",
		});
	}
	const digits = hex.slice(2);
	if (digits.length === 0) {
		throw new InvalidRangeError(
			"Empty hex string cannot be converted to number",
			{
				code: -32602,
				value: hex,
				expected: `value <= ${Number.MAX_SAFE_INTEGER}`,
				docsPath: "/primitives/hex#error-handling",
			},
		);
	}
	if (!HEX_DIGITS_REGEX.test(digits)) {
		throw new InvalidFormatError(`Invalid hex characters in: ${hex}`, {
			code: "HEX_INVALID_CHARACTER",
			value: hex,
			expected: "valid hex characters (0-9, a-f, A-F)",
			docsPath: "/primitives/hex#error-handling",
		});
	}
	const num = Number.parseInt(digits, 16);
	if (!Number.isSafeInteger(num)) {
		throw new InvalidRangeError("Hex value exceeds MAX_SAFE_INTEGER", {
			code: -32602,
			value: hex,
			expected: `value <= ${Number.MAX_SAFE_INTEGER}`,
			context: { parsedValue: num, maxSafeInteger: Number.MAX_SAFE_INTEGER },
			docsPath: "/primitives/hex#error-handling",
		});
	}
	return num;
}
