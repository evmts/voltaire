import { IsValid } from "./ChecksumAddress.js";

/**
 * Factory: Check if string has valid EIP-55 checksum
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {Object} deps - Crypto dependencies
 * @param {(data: Uint8Array) => Uint8Array} deps.keccak256 - Keccak256 hash function
 * @returns {(str: string) => boolean} Function that validates EIP-55 checksum
 * @throws {never}
 *
 * @example
 * ```typescript
 * import { IsValidChecksum } from '@tevm/voltaire/Address/functional'
 * import { hash as keccak256 } from '@tevm/voltaire/Keccak256'
 *
 * const isValidChecksum = IsValidChecksum({ keccak256 })
 * if (isValidChecksum("0x742d35Cc6634c0532925a3b844bc9e7595F251E3")) {
 *   console.log("Valid checksum")
 * }
 * ```
 */
export function IsValidChecksum({ keccak256 }) {
	return IsValid({ keccak256 });
}
