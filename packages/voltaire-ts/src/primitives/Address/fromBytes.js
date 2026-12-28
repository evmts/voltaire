import { SIZE } from "./constants.js";
import { InvalidAddressLengthError } from "./errors.js";

/**
 * Create Address from raw bytes (standard form)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {Uint8Array} bytes - Raw 20-byte array
 * @returns {import('./AddressType.js').AddressType} Address
 * @throws {InvalidAddressLengthError} If bytes is not a Uint8Array or its length is not 20
 *
 * @example
 * ```typescript
 * const bytes = new Uint8Array(20);
 * const addr = Address.fromBytes(bytes);
 * ```
 */
export function fromBytes(bytes) {
	if (!(bytes instanceof Uint8Array)) {
		throw new InvalidAddressLengthError("Address bytes must be a Uint8Array", {
			value: bytes,
			expected: `${SIZE}-byte Uint8Array`,
		});
	}
	if (bytes.length !== SIZE) {
		throw new InvalidAddressLengthError("Invalid address length", {
			value: bytes,
			context: { actualLength: bytes.length },
		});
	}
	return /** @type {import('./AddressType.js').AddressType} */ (
		new Uint8Array(bytes)
	);
}
