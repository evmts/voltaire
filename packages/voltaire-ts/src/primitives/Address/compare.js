import { SIZE } from "./constants.js";

/**
 * Compare two addresses lexicographically
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {import('./AddressType.js').AddressType} address - First address
 * @param {import('./AddressType.js').AddressType} other - Address to compare with
 * @returns {number} -1 if address < other, 0 if equal, 1 if address > other
 * @throws {never}
 *
 * @example
 * ```typescript
 * const sorted = addresses.sort((a, b) => Address.compare(a, b));
 * ```
 */
export function compare(address, other) {
	for (let i = 0; i < SIZE; i++) {
		const thisByte = address[i] ?? 0;
		const otherByte = other[i] ?? 0;
		if (thisByte < otherByte) return -1;
		if (thisByte > otherByte) return 1;
	}
	return 0;
}
