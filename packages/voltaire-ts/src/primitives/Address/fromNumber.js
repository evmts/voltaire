import { SIZE } from "./constants.js";
import { InvalidValueError } from "./errors.js";

/**
 * Create Address from number value (takes lower 160 bits) (standard form)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {bigint | number} value - Number or bigint value
 * @returns {import('./AddressType.js').AddressType} Address from lower 160 bits
 * @throws {InvalidValueError} If value is negative, is a non-integer number, or is not a number or bigint
 *
 * @example
 * ```typescript
 * const addr = Address.fromNumber(0x742d35Cc6634C0532925a3b844Bc9e7595f251e3n);
 * const addr2 = Address.fromNumber(12345);
 * ```
 */
export function fromNumber(value) {
	/** @type {bigint} */
	let bigintValue;
	if (typeof value === "number") {
		if (!Number.isInteger(value)) {
			throw new InvalidValueError(
				`Address value must be a finite integer, got ${value}`,
				{
					value,
					expected: "non-negative finite integer or bigint",
				},
			);
		}
		bigintValue = BigInt(value);
	} else if (typeof value === "bigint") {
		bigintValue = value;
	} else {
		throw new InvalidValueError("Address value must be a number or bigint", {
			value,
			expected: "non-negative finite integer or bigint",
		});
	}

	if (bigintValue < 0n) {
		throw new InvalidValueError("Address value cannot be negative", {
			value: bigintValue,
		});
	}

	const bytes = new Uint8Array(SIZE);
	let v = bigintValue & ((1n << 160n) - 1n);
	for (let i = 19; i >= 0; i--) {
		bytes[i] = Number(v & 0xffn);
		v >>= 8n;
	}
	return /** @type {import('./AddressType.js').AddressType} */ (bytes);
}
