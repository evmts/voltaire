import { compare } from "./compare.js";

/**
 * Check if this address is less than other
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {import('./AddressType.js').AddressType} address - First address
 * @param {import('./AddressType.js').AddressType} other - Address to compare with
 * @returns {boolean} True if address < other
 * @throws {never}
 *
 * @example
 * ```typescript
 * const low = Address.fromNumber(1);
 * const high = Address.fromNumber(2);
 * Address.lessThan(low, high); // true
 * Address.lessThan(low, low); // false
 * ```
 */
export function lessThan(address, other) {
	return compare(address, other) < 0;
}
