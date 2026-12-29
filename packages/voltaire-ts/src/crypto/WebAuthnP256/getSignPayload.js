import { getAuthenticatorData } from "./getAuthenticatorData.js";
import { getClientDataJSON } from "./getClientDataJSON.js";
import { toBytes } from "./toBytes.js";
import { toMetadata } from "./toMetadata.js";
import { toPayload } from "./toPayload.js";

/**
 * Build the bytes an authenticator would sign for a challenge
 *
 * Use it to produce a WebAuthn signature from a P256 key you hold, for example
 * in tests. `WebCryptoP256.sign` accepts the payload as is. `P256.sign` takes a
 * digest, so hash the payload with SHA-256 first.
 *
 * @see https://voltaire.tevm.sh/crypto/webauthn-p256 for WebAuthnP256 documentation
 * @since 0.8.0
 * @param {import('./WebAuthnP256Type.js').GetSignPayloadOptions} options - Challenge, relying party and origin
 * @returns {import('./WebAuthnP256Type.js').SignPayload} Payload to sign and the metadata that verifies it
 * @throws {InvalidFormatError} If a string challenge is not valid hex
 * @throws {RangeError} If `flag` or `signCount` is out of range
 * @example
 * ```javascript
 * import * as WebAuthnP256 from './crypto/WebAuthnP256/index.js';
 * const { metadata, payload } = WebAuthnP256.getSignPayload({
 *   challenge: '0xdeadbeef',
 *   origin: 'https://example.com',
 *   rpId: 'example.com',
 * });
 * const signature = P256.sign(SHA256.hash(payload), privateKey);
 * ```
 */
export function getSignPayload(options) {
	const authenticatorData = getAuthenticatorData(options);
	const clientDataJSON = getClientDataJSON({
		...options,
		type: "webauthn.get",
	});
	return {
		metadata: toMetadata(
			authenticatorData,
			clientDataJSON,
			options.userVerification ?? "required",
		),
		payload: toPayload(toBytes(authenticatorData), clientDataJSON),
	};
}
