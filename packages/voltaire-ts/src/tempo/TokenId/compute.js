import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import { assertBytes, concatBytes } from "../codec.js";

/**
 * Get the ID that a TIP-20 token will have before it is created
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @see https://tempo.com/docs/concepts/stablecoins/
 * @since 0.8.0
 * @param {{ salt: Uint8Array, sender: import('../../primitives/Address/AddressType.js').AddressType }} options - 32-byte salt and the account that creates the token
 * @returns {bigint} First 8 bytes of `keccak256(abi.encode(sender, salt))`
 * @throws {InvalidLengthError} If the salt is not 32 bytes or the sender is not 20 bytes
 * @example
 * ```javascript
 * import { TokenId } from '@tevm/voltaire/tempo';
 * const id = TokenId.compute({ salt: new Uint8Array(32), sender });
 * ```
 */
export function compute({ salt, sender }) {
	assertBytes(sender, "sender", 20);
	assertBytes(salt, "salt", 32);
	const hash = keccak256(concatBytes(new Uint8Array(12), sender, salt));
	return new DataView(hash.buffer, hash.byteOffset).getBigUint64(0);
}
