import { from as fromAddress } from "./from.js";
import { fromHex } from "./fromHex.js";
import { isValid as isValidAddress } from "./isValid.js";
import { toHex } from "./toHex.js";

const textEncoder = new TextEncoder();

/**
 * @typedef {import('../Hex/HexType.js').HexType & { readonly __variant: 'Address'; readonly __checksummed: true }} Checksummed
 */

/**
 * Factory: Create checksummed address from any input
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {Object} deps - Crypto dependencies
 * @param {(data: Uint8Array) => Uint8Array} deps.keccak256 - Keccak256 hash function
 * @returns {(value: number | bigint | string | Uint8Array) => Checksummed} Function that converts to checksummed address
 * @throws {InvalidValueError} If the returned function receives a negative number, a non-integer number, or an unsupported type
 * @throws {InvalidHexFormatError} If the returned function receives a string that is not a 0x-prefixed 20-byte hex string
 * @throws {InvalidAddressLengthError} If the returned function receives bytes whose length is not 20
 *
 * @example
 * ```typescript
 * import { From } from '@tevm/voltaire/Address/functional'
 * import { hash as keccak256 } from '@tevm/voltaire/Keccak256'
 *
 * const from = From({ keccak256 })
 * const checksummed = from("0x742d35cc6634c0532925a3b844bc9e7595f251e3")
 * // "0x742d35Cc6634c0532925a3b844bc9e7595F251E3"
 * ```
 */
export function From({ keccak256 }) {
	return function from(value) {
		const addr = fromAddress(value);
		// toHex emits lowercase digits, which EIP-55 hashes as ASCII.
		const addrLower = toHex(addr).slice(2);

		// Hash the lowercase address
		const hash = keccak256(textEncoder.encode(addrLower));

		// Apply checksum: uppercase if hash nibble >= 8
		let checksummed = "0x";
		for (let i = 0; i < addrLower.length; i++) {
			const char = addrLower[i];
			if (char === undefined) break;

			const hashByte = hash[Math.floor(i / 2)];
			if (hashByte === undefined) break;

			const hashNibble = i % 2 === 0 ? hashByte >> 4 : hashByte & 0x0f;

			checksummed += hashNibble >= 8 ? char.toUpperCase() : char;
		}

		return /** @type {Checksummed} */ (checksummed);
	};
}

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
 * import { IsValid } from '@tevm/voltaire/Address/functional'
 * import { hash as keccak256 } from '@tevm/voltaire/Keccak256'
 *
 * const isValid = IsValid({ keccak256 })
 * if (isValid("0x742d35Cc6634c0532925a3b844bc9e7595F251E3")) {
 *   console.log("Valid checksum")
 * }
 * ```
 */
export function IsValid({ keccak256 }) {
	const from = From({ keccak256 });
	return function isValid(str) {
		if (typeof str !== "string") return false;
		if (!isValidAddress(str)) return false;
		try {
			const addr = fromHex(str.startsWith("0x") ? str : `0x${str}`);
			const checksummed = from(addr);
			return checksummed === (str.startsWith("0x") ? str : `0x${str}`);
		} catch {
			return false;
		}
	};
}
