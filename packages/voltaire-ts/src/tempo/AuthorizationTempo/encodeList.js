import { encodeUint } from "../codec.js";
import { serialize } from "../SignatureEnvelope/serialize.js";

/**
 * @param {readonly import('./AuthorizationTempoType.js').SignedAuthorizationTempo[]} list
 * @returns {Uint8Array[][]} RLP tuples `[chainId, address, nonce, signature]`
 */
export function encodeList(list) {
	return list.map(({ address, chainId, nonce, signature }) => [
		encodeUint(chainId),
		address,
		encodeUint(nonce),
		serialize(signature),
	]);
}
