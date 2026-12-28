import { assertUint } from "../codec.js";
import { fromAddress } from "./fromAddress.js";

/**
 * Get the ID of a TIP-20 token
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @see https://tempo.com/docs/concepts/stablecoins/
 * @since 0.8.0
 * @param {bigint | import('../../primitives/Address/AddressType.js').AddressType} value - Token ID or token address
 * @returns {bigint} Token ID
 * @throws {InvalidFormatError} If the address is not a TIP-20 token
 * @throws {InvalidRangeError} If the ID exceeds 144 bits
 * @example
 * ```javascript
 * import { TokenId } from '@tevm/voltaire/tempo';
 * TokenId.from(1n); // 1n
 * ```
 */
export function from(value) {
	if (typeof value !== "bigint") return fromAddress(value);
	assertUint(value, "token ID", 144);
	return value;
}
