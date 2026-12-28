import * as Hex from "../Hex/index.js";
import { InvalidHexFormatError, InvalidValueError } from "./errors.js";
import { fromBytes } from "./fromBytes.js";
import { fromNumber } from "./fromNumber.js";

/**
 * Create Address from various input types (universal constructor)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {number | bigint | string | Uint8Array | number[]} value - Number, bigint, hex string, Uint8Array, or number array
 * @returns {import('./AddressType.js').AddressType} Address
 * @throws {InvalidValueError} If value type is unsupported, or a number is negative or not an integer
 * @throws {InvalidHexFormatError} If a string is not a 0x-prefixed 20-byte hex string
 * @throws {InvalidAddressLengthError} If a Uint8Array or number array does not have 20 bytes
 *
 * @example
 * ```typescript
 * const addr1 = Address.from(0x742d35Cc6634C0532925a3b844Bc9e7595f251e3n);
 * const addr2 = Address.from(12345);
 * const _addr3 = Address.from("0x742d35Cc6634C0532925a3b844Bc9e7595f251e3");
 * const addr4 = Address.from(new Uint8Array(20));
 * const addr5 = Address.from([0x74, 0x2d, 0x35, ...]);
 * ```
 */
export function from(value) {
	if (typeof value === "number" || typeof value === "bigint") {
		return fromNumber(value);
	}
	if (Array.isArray(value)) {
		return fromBytes(new Uint8Array(value));
	}
	if (typeof value === "string") {
		// Normalize to lowercase
		const normalized = /** @type {`0x${string}`} */ (value.toLowerCase());
		try {
			// Parse hex string to bytes
			const bytes = Hex.toBytes(normalized);
			return fromBytes(bytes);
		} catch (error) {
			throw new InvalidHexFormatError(
				error instanceof Error ? error.message : "Invalid address format",
			);
		}
	}
	if (value instanceof Uint8Array) {
		return fromBytes(value);
	}
	throw new InvalidValueError("Unsupported address value type", {
		value,
		expected: "number, bigint, string, Uint8Array, or number[]",
	});
}
