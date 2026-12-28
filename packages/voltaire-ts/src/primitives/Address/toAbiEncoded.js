/**
 * Convert Address to ABI-encoded bytes (32 bytes, left-padded)
 *
 * Ethereum ABI encoding pads addresses to 32 bytes by prepending 12 zero bytes.
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {import('./AddressType.js').AddressType} address - Address to encode
 * @returns {Uint8Array} 32-byte ABI-encoded Uint8Array
 * @throws {RangeError} If address is longer than 20 bytes, which a valid Address never is
 *
 * @example
 * ```typescript
 * const addr = Address.fromHex("0x742d35Cc6634C0532925a3b844Bc9e7595f251e3");
 * const encoded = Address.toAbiEncoded(addr);
 * // encoded.length === 32
 * ```
 */
export function toAbiEncoded(address) {
	const result = new Uint8Array(32);
	result.set(address, 12);
	return result;
}
