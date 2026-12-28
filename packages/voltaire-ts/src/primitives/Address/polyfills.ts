/**
 * Polyfills for Uint8Array methods that may not be available in all environments
 */
import * as Base64 from "../Base64/index.js";
import { parseHexByte } from "../Hex/parseHexByte.js";
import {
	InvalidAddressLengthError,
	InvalidHexFormatError,
	InvalidHexStringError,
} from "./errors.js";

/**
 * Convert Uint8Array to hex string with 0x prefix
 *
 * @see https://voltaire.tevm.sh/primitives/address/uint8array-methods for Uint8Array method documentation
 * @param this - Uint8Array to convert
 * @returns Lowercase hex string with 0x prefix
 * @throws {never}
 * @example
 * ```typescript
 * import { toHexPolyfill } from './primitives/Address/polyfills.js';
 * toHexPolyfill.call(new Uint8Array([0x12, 0x34])); // "0x1234"
 * ```
 */
export function toHexPolyfill(this: Uint8Array): string {
	let hex = "0x";
	for (let i = 0; i < this.length; i++) {
		hex += this[i]?.toString(16).padStart(2, "0");
	}
	return hex;
}

/**
 * Set Uint8Array from hex string (with or without 0x prefix)
 *
 * @see https://voltaire.tevm.sh/primitives/address/uint8array-methods for Uint8Array method documentation
 * @param this - Uint8Array to write into
 * @param hex - Hex string to decode
 * @returns Nothing. The decoded bytes are written to the start of the array
 * @throws {InvalidHexFormatError} If hex string has odd length
 * @throws {InvalidAddressLengthError} If hex data exceeds output array
 * @throws {InvalidHexStringError} If `Number.parseInt` reads no hex value from a character pair, such as "zz". A pair such as "1z" is read as 1 and does not throw
 * @example
 * ```typescript
 * import { setFromHexPolyfill } from './primitives/Address/polyfills.js';
 * const bytes = new Uint8Array(2);
 * setFromHexPolyfill.call(bytes, '0x1234'); // bytes = [0x12, 0x34]
 * ```
 */
export function setFromHexPolyfill(this: Uint8Array, hex: string): void {
	const str = hex.startsWith("0x") ? hex.slice(2) : hex;

	if (str.length % 2 !== 0) {
		throw new InvalidHexFormatError("Invalid hex string length", {
			value: hex,
			expected: "Even-length hex string",
		});
	}

	if (str.length / 2 > this.length) {
		throw new InvalidAddressLengthError("Output array too small", {
			value: str.length / 2,
			expected: `${this.length} bytes or less`,
		});
	}

	for (let i = 0; i < str.length; i += 2) {
		const byte = parseHexByte(str, i);
		if (Number.isNaN(byte)) {
			throw new InvalidHexStringError("Invalid hex character", {
				value: str.slice(i, i + 2),
				expected: "Valid hexadecimal characters (0-9, a-f, A-F)",
				context: { position: i },
			});
		}
		this[i / 2] = byte;
	}
}

/**
 * Convert Uint8Array to base64 string
 *
 * @see https://voltaire.tevm.sh/primitives/address/uint8array-methods for Uint8Array method documentation
 * @param this - Uint8Array to convert
 * @returns Standard base64 string with padding
 * @throws {never}
 * @example
 * ```typescript
 * import { toBase64Polyfill } from './primitives/Address/polyfills.js';
 * toBase64Polyfill.call(new Uint8Array([72, 101, 108, 108, 111])); // "SGVsbG8="
 * ```
 */
export function toBase64Polyfill(this: Uint8Array): string {
	return Base64.encode(this) as unknown as string;
}

/**
 * Set Uint8Array from base64 string
 *
 * @see https://voltaire.tevm.sh/primitives/address/uint8array-methods for Uint8Array method documentation
 * @param this - Uint8Array to write into
 * @param b64 - Standard base64 string with padding
 * @returns Nothing. The decoded bytes are written to the start of the array
 * @throws {InvalidHexFormatError} If base64 string format is invalid
 * @throws {InvalidAddressLengthError} If decoded data exceeds output array
 * @example
 * ```typescript
 * import { setFromBase64Polyfill } from './primitives/Address/polyfills.js';
 * const bytes = new Uint8Array(5);
 * setFromBase64Polyfill.call(bytes, 'SGVsbG8='); // bytes = [72, 101, 108, 108, 111]
 * ```
 */
export function setFromBase64Polyfill(this: Uint8Array, b64: string): void {
	// Validate base64 string
	if (!/^[A-Za-z0-9+/]*={0,2}$/.test(b64)) {
		throw new InvalidHexFormatError("Invalid base64 string", {
			value: b64,
			expected: "Valid base64 string (A-Za-z0-9+/=)",
		});
	}

	let decoded: Uint8Array;

	try {
		decoded = Base64.decode(b64);
	} catch (_e) {
		throw new InvalidHexFormatError("Invalid base64 string", {
			value: b64,
			expected: "Valid base64 string",
		});
	}

	if (decoded.length > this.length) {
		throw new InvalidAddressLengthError("Output array too small", {
			value: decoded.length,
			expected: `${this.length} bytes or less`,
		});
	}

	this.set(decoded);
}
