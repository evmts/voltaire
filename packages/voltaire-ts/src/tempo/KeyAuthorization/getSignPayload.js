import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import { encode } from "../../primitives/Rlp/encode.js";
import { encodeFields } from "./encodeFields.js";

/**
 * Get the hash that the account's root key signs to authorize an access key
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {import('./KeyAuthorizationType.js').KeyAuthorizationInput} authorization - Key authorization. Its signature is ignored.
 * @returns {import('../../primitives/Hash/HashType.js').HashType} Keccak-256 hash of the RLP-encoded fields
 * @throws {InvalidFormatError} If the key type is unknown
 * @throws {InvalidLengthError} If an address, selector or witness has the wrong size
 * @throws {InvalidRangeError} If an integer is out of range
 * @example
 * ```javascript
 * import { KeyAuthorization } from '@tevm/voltaire/tempo';
 * const payload = KeyAuthorization.getSignPayload(authorization);
 * ```
 */
export function getSignPayload(authorization) {
	return /** @type {import('../../primitives/Hash/HashType.js').HashType} */ (
		/** @type {Uint8Array} */ (keccak256(encode(encodeFields(authorization))))
	);
}
