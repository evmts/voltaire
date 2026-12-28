import { InvalidFormatError } from "../../primitives/errors/index.js";
import { assertBytes } from "../codec.js";
import { PREFIX } from "./constants.js";

/**
 * Get the ID of the TIP-20 token at an address
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @see https://tempo.com/docs/concepts/stablecoins/
 * @since 0.8.0
 * @param {import('../../primitives/Address/AddressType.js').AddressType} address - Token address
 * @returns {bigint} Token ID
 * @throws {InvalidFormatError} If the address does not start with `0x20c0`
 * @throws {InvalidLengthError} If the address is not 20 bytes
 * @example
 * ```javascript
 * import { Address } from '@tevm/voltaire';
 * import { TokenId } from '@tevm/voltaire/tempo';
 * TokenId.fromAddress(Address.from('0x20c0000000000000000000000000000000000001')); // 1n
 * ```
 */
export function fromAddress(address) {
	assertBytes(address, "token address", 20);
	if (PREFIX.some((byte, index) => address[index] !== byte)) {
		throw new InvalidFormatError("Invalid token address: not a TIP-20 token", {
			code: -32602,
			value: address,
			expected: "an address that starts with 0x20c0",
			docsPath: "/tempo#error-handling",
		});
	}
	return address
		.slice(PREFIX.length)
		.reduce((id, byte) => (id << 8n) | BigInt(byte), 0n);
}
