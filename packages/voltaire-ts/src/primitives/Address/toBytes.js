/**
 * Convert Address to Uint8Array
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {import('./AddressType.js').AddressType} address - Address to convert
 * @returns {Uint8Array} New Uint8Array with a copy of the address bytes
 * @throws {never}
 *
 * @example
 * ```typescript
 * const addr = Address.from("0x742d35Cc6634C0532925a3b844Bc9e7595f251e3");
 * const bytes = Address.toBytes(addr);
 * console.log(bytes); // Uint8Array(20) [...]
 * ```
 */
export function toBytes(address) {
	return new Uint8Array(address);
}
