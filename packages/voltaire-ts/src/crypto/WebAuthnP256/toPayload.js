import { hash as sha256 } from "../SHA256/hash.js";

/**
 * Build the message an authenticator signs:
 * `authenticatorData || SHA-256(clientDataJSON)`.
 *
 * @param {Uint8Array} authenticatorData
 * @param {string} clientDataJSON
 * @returns {Uint8Array}
 */
export function toPayload(authenticatorData, clientDataJSON) {
	const clientDataHash = sha256(new TextEncoder().encode(clientDataJSON));
	const payload = new Uint8Array(
		authenticatorData.length + clientDataHash.length,
	);
	payload.set(authenticatorData, 0);
	payload.set(clientDataHash, authenticatorData.length);
	return payload;
}
