import { toBytes } from "../../primitives/Hex/toBytes.js";
import { concatBytes } from "../codec.js";

/**
 * @param {import('./SignatureEnvelopeType.js').WebAuthnEnvelope["metadata"]} metadata
 * @returns {Uint8Array} `authenticatorData || clientDataJSON`
 */
export function encodeWebAuthnData({ authenticatorData, clientDataJSON }) {
	return concatBytes(
		toBytes(authenticatorData),
		new TextEncoder().encode(clientDataJSON),
	);
}
