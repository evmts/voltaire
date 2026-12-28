import { encode } from "../../primitives/Rlp/encode.js";
import { encodeTuple } from "./encodeTuple.js";
import { from } from "./from.js";

/**
 * Encode a key authorization, to store it or send it to another party
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {import('./KeyAuthorizationType.js').KeyAuthorizationInput} authorization - Key authorization
 * @returns {Uint8Array} RLP-encoded `[fields, signature?]`
 * @throws {InvalidFormatError} If the key type is unknown or the signature is malformed
 * @throws {InvalidLengthError} If an address, selector or witness has the wrong size
 * @throws {InvalidRangeError} If an integer is out of range
 * @example
 * ```javascript
 * import { KeyAuthorization } from '@tevm/voltaire/tempo';
 * const bytes = KeyAuthorization.serialize(authorization);
 * ```
 */
export function serialize(authorization) {
	return encode(encodeTuple(from(authorization)));
}
