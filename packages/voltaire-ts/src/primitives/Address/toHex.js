import { encodeHexDigits } from "../Hex/encodeHexDigits.js";

/**
 * Convert Address to hex string
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {import('./AddressType.js').AddressType} address - Address to convert
 * @returns {import('../Hex/index.js').HexType} Lowercase hex string with 0x prefix
 * @throws {never}
 *
 * @example
 * ```typescript
 * const hex = Address.toHex(addr);
 * // "0x742d35cc6634c0532925a3b844bc9e7595f251e3"
 * ```
 */
export function toHex(address) {
	return /** @type {import('../Hex/index.js').HexType} */ (
		`0x${encodeHexDigits(address)}`
	);
}
