import { InvalidFormatError, InvalidLengthError } from "../errors/index.js";
import { hexCharToValue } from "./utils.js";

const HEX_CHARS = "0123456789abcdef";

/**
 * Validate hex operand prefix and even digit length.
 * @param {string} value
 * @returns {string}
 */
function validateHexDigits(value) {
	if (!value.startsWith("0x")) {
		throw new InvalidFormatError("Invalid hex format: missing 0x prefix", {
			code: "HEX_MISSING_PREFIX",
			value,
			expected: "0x-prefixed hex string",
			docsPath: "/primitives/hex#error-handling",
		});
	}
	const digits = value.slice(2);
	if (digits.length % 2 !== 0) {
		throw new InvalidLengthError("Invalid hex length: odd number of digits", {
			code: "HEX_ODD_LENGTH",
			value,
			expected: "even number of hex digits",
			docsPath: "/primitives/hex#error-handling",
		});
	}
	return digits;
}

/**
 * XOR with another hex string of same length
 *
 * @see https://voltaire.tevm.sh/primitives/hex for Hex documentation
 * @since 0.0.0
 * @param {string} hex - First hex string
 * @param {string} other - Hex string to XOR with
 * @returns {string} XOR result
 * @throws {InvalidFormatError} If missing 0x prefix or contains invalid hex characters
 * @throws {InvalidLengthError} If hex has odd number of digits or lengths don't match
 * @example
 * ```javascript
 * import * as Hex from './primitives/Hex/index.js';
 * const hex = Hex.from('0x12');
 * const result = Hex.xor(hex, '0x34'); // '0x26'
 * ```
 */
export function xor(hex, other) {
	const digitsA = validateHexDigits(hex);
	const digitsB = validateHexDigits(other);

	if (digitsA.length !== digitsB.length) {
		throw new InvalidLengthError("Hex strings must have same length for XOR", {
			code: "HEX_LENGTH_MISMATCH",
			value: hex,
			expected: `${digitsB.length / 2} bytes`,
			context: {
				hexLength: digitsA.length / 2,
				otherLength: digitsB.length / 2,
			},
			docsPath: "/primitives/hex#error-handling",
		});
	}

	let result = "0x";
	for (let i = 0; i < digitsA.length; i++) {
		const nibA = hexCharToValue(digitsA[i]);
		if (nibA === null) {
			throw new InvalidFormatError(
				`Invalid hex character at position ${i + 2}: '${digitsA[i] ?? ""}'`,
				{
					code: "HEX_INVALID_CHARACTER",
					value: hex,
					expected: "valid hex characters (0-9, a-f, A-F)",
					context: { position: i + 2, character: digitsA[i] ?? "" },
					docsPath: "/primitives/hex#error-handling",
				},
			);
		}
		const nibB = hexCharToValue(digitsB[i]);
		if (nibB === null) {
			throw new InvalidFormatError(
				`Invalid hex character at position ${i + 2}: '${digitsB[i] ?? ""}'`,
				{
					code: "HEX_INVALID_CHARACTER",
					value: other,
					expected: "valid hex characters (0-9, a-f, A-F)",
					context: { position: i + 2, character: digitsB[i] ?? "" },
					docsPath: "/primitives/hex#error-handling",
				},
			);
		}
		result += HEX_CHARS[nibA ^ nibB];
	}

	return /** @type {import('./HexType.js').HexType} */ (result);
}
