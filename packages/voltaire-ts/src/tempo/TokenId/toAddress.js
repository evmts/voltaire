import { PREFIX } from "./constants.js";
import { from } from "./from.js";

/**
 * Get the address of a TIP-20 token
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @see https://tempo.com/docs/concepts/stablecoins/
 * @since 0.8.0
 * @param {bigint | import('../../primitives/Address/AddressType.js').AddressType} value - Token ID or token address
 * @returns {import('../../primitives/Address/AddressType.js').AddressType} Token address
 * @throws {InvalidFormatError} If the address is not a TIP-20 token
 * @throws {InvalidRangeError} If the ID exceeds 144 bits
 * @example
 * ```javascript
 * import { TokenId } from '@tevm/voltaire/tempo';
 * const feeToken = TokenId.toAddress(1n);
 * ```
 */
export function toAddress(value) {
	const id = from(value);
	const address = new Uint8Array(20);
	address.set(PREFIX);
	for (let i = 19, rest = id; rest > 0n; i--, rest >>= 8n) {
		address[i] = Number(rest & 0xffn);
	}
	return /** @type {import('../../primitives/Address/AddressType.js').AddressType} */ (
		address
	);
}
