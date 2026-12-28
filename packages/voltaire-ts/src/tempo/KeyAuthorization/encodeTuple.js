import { serialize } from "../SignatureEnvelope/serialize.js";
import { encodeFields } from "./encodeFields.js";

/**
 * @param {import('./KeyAuthorizationType.js').KeyAuthorizationType} authorization
 * @returns {import('../../primitives/Rlp/RlpType.js').Encodable[]} RLP tuple `[fields, signature?]`
 */
export function encodeTuple(authorization) {
	const fields = encodeFields(authorization);
	return authorization.signature
		? [fields, serialize(authorization.signature)]
		: [fields];
}
