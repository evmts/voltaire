import { From } from "./ChecksumAddress.js";

/**
 * Factory: Convert Address to EIP-55 checksummed hex string
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {Object} deps - Crypto dependencies
 * @param {(data: Uint8Array) => Uint8Array} deps.keccak256 - Keccak256 hash function
 * @returns {(address: import('./AddressType.js').AddressType) => import('./ChecksumAddress.js').Checksummed} Function that converts Address to checksummed hex string
 * @throws {InvalidAddressLengthError} If the returned function receives bytes whose length is not 20
 * @throws {InvalidHexFormatError} If the returned function receives a string that is not a 0x-prefixed 20-byte hex string
 * @throws {InvalidValueError} If the returned function receives a negative number, a non-integer number, or an unsupported type
 *
 * @example
 * ```typescript
 * import { from, ToChecksummed } from '@tevm/voltaire/Address/functional'
 * import { hash as keccak256 } from '@tevm/voltaire/Keccak256'
 *
 * const toChecksummed = ToChecksummed({ keccak256 })
 * const addr = from("0x742d35cc6634c0532925a3b844bc9e7595f251e3")
 * const checksummed = toChecksummed(addr)
 * // "0x742d35Cc6634c0532925a3b844bc9e7595F251E3"
 * ```
 */
export function ToChecksummed({ keccak256 }) {
	return From({ keccak256 });
}
