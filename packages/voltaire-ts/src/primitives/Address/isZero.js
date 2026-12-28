/**
 * Check if address is zero address
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {import('./AddressType.js').AddressType} address - Address to check
 * @returns {boolean} True if all bytes are zero
 * @throws {never}
 *
 * @example
 * ```typescript
 * if (Address.isZero(addr)) {
 *   console.log("Zero address");
 * }
 * ```
 */
export function isZero(address) {
	return address.every((b) => b === 0);
}
