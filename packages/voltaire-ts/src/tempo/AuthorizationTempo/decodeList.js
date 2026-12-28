import { DecodingError } from "../../primitives/errors/index.js";
import {
	decodeBytesField,
	decodeListField,
	decodeUint,
} from "../../primitives/Transaction/utils.js";
import { decodeAddressField } from "../codec.js";
import { deserialize } from "../SignatureEnvelope/deserialize.js";

/**
 * @param {import('../../primitives/Rlp/RlpType.js').BrandedRlp | undefined} field
 * @returns {import('./AuthorizationTempoType.js').SignedAuthorizationTempo[]}
 */
export function decodeList(field) {
	return decodeListField(field, "authorizationList").map((item) => {
		const tuple = decodeListField(item, "authorization");
		if (tuple.length !== 4) {
			throw new DecodingError(
				`Invalid authorization: expected 4 fields, got ${tuple.length}`,
				{ code: -32602, docsPath: "/tempo#error-handling" },
			);
		}
		return {
			address: decodeAddressField(tuple[1], "authorization address"),
			chainId: decodeUint(tuple[0], 32, "authorization chainId"),
			nonce: decodeUint(tuple[2], 8, "authorization nonce"),
			signature: deserialize(
				decodeBytesField(tuple[3], "authorization signature"),
			),
		};
	});
}
