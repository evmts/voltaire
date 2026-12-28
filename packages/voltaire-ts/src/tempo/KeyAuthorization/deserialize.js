import { decode } from "../../primitives/Rlp/decode.js";
import { assertCanonical } from "../assertCanonical.js";
import { assertBytes } from "../codec.js";
import { decodeTuple } from "./decodeTuple.js";
import { serialize } from "./serialize.js";

/**
 * Decode a key authorization
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {Uint8Array} bytes - Output of `KeyAuthorization.serialize`
 * @returns {import('./KeyAuthorizationType.js').KeyAuthorizationType} Key authorization
 * @throws {DecodingError} If a field is malformed, or the encoding is not canonical
 * @throws {RlpDecodingError} If the input is not RLP
 * @throws {InvalidFormatError} If an access key signed the authorization
 * @example
 * ```javascript
 * import { KeyAuthorization } from '@tevm/voltaire/tempo';
 * const authorization = KeyAuthorization.deserialize(bytes);
 * ```
 */
export function deserialize(bytes) {
	assertBytes(bytes, "key authorization");
	const authorization = decodeTuple(decode(bytes).data);
	assertCanonical(bytes, serialize(authorization), "key authorization");
	return authorization;
}
