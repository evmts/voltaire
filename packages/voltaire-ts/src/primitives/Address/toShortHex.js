import { toHex } from "./toHex.js";

/**
 * Format address with shortened display
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {import('./AddressType.js').AddressType} address - Address to format
 * @param {number} [prefixLength=6] - Number of hex digits to show after the 0x prefix
 * @param {number} [suffixLength=4] - Number of hex digits to show at end
 * @returns {string} Shortened address like "0x742d35...51e3", or the full hex string if prefixLength + suffixLength is 40 or more
 * @throws {never}
 *
 * @example
 * ```typescript
 * const addr = Address.fromHex("0x742d35cc6634c0532925a3b844bc9e7595f251e3");
 * const short = Address.toShortHex(addr);
 * // "0x742d35...51e3"
 * const custom = Address.toShortHex(addr, 8, 6);
 * // "0x742d35cc...f251e3"
 * ```
 */
export function toShortHex(address, prefixLength, suffixLength) {
	const prefix = prefixLength ?? 6;
	const suffix = suffixLength ?? 4;

	const hex = toHex(address);
	if (prefix + suffix >= 40) return hex;
	return `${hex.slice(0, 2 + prefix)}...${hex.slice(-suffix)}`;
}
