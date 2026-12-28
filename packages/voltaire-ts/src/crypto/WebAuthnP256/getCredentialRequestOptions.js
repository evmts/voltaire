import { decodeUrlSafe } from "../../primitives/Base64/decodeUrlSafe.js";
import { browser } from "./browser.js";
import { toBytes } from "./toBytes.js";

/**
 * Build the options for `navigator.credentials.get`
 *
 * @see https://voltaire.tevm.sh/crypto/webauthn-p256 for WebAuthnP256 documentation
 * @since 0.8.0
 * @param {import('./WebAuthnP256Type.js').GetCredentialRequestOptions} options - Assertion options
 * @returns {import('./WebAuthnP256Type.js').CredentialAssertionRequest} Options that request an assertion over the challenge
 * @throws {InvalidFormatError} If a string challenge is not valid hex
 * @throws {DecodingError} If a credential ID is not base64url
 * @example
 * ```javascript
 * import * as WebAuthnP256 from './crypto/WebAuthnP256/index.js';
 * const options = WebAuthnP256.getCredentialRequestOptions({
 *   challenge: '0xdeadbeef',
 *   rpId: 'example.com',
 * });
 * const assertion = await navigator.credentials.get(options);
 * ```
 */
export function getCredentialRequestOptions(options) {
	const { credentialId } = options;
	const ids = typeof credentialId === "string" ? [credentialId] : credentialId;
	return {
		publicKey: {
			...(ids && {
				allowCredentials: ids.map((id) => ({
					id: toBytes(decodeUrlSafe(id)),
					type: /** @type {const} */ ("public-key"),
				})),
			}),
			challenge: toBytes(options.challenge),
			...(options.extensions && { extensions: options.extensions }),
			rpId: options.rpId ?? browser.location.hostname,
			...(options.timeout !== undefined && { timeout: options.timeout }),
			userVerification: options.userVerification ?? "required",
		},
	};
}
