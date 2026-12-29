import { browser } from "./browser.js";
import { CreateCredentialError } from "./errors.js";
import { getCredentialCreationOptions } from "./getCredentialCreationOptions.js";
import { parseAttestationPublicKey } from "./parseAttestationPublicKey.js";
import { toError } from "./toError.js";

/**
 * Register a P256 credential, such as a passkey
 *
 * Prompts the user, then returns the credential ID and public key. Store both:
 * later signatures identify the credential but do not contain its public key.
 *
 * This function does not check the attestation. A server that relies on
 * registration must verify `raw.response` itself.
 *
 * @see https://voltaire.tevm.sh/crypto/webauthn-p256 for WebAuthnP256 documentation
 * @since 0.8.0
 * @param {import('./WebAuthnP256Type.js').CreateCredentialOptions} options - Registration options
 * @returns {Promise<import('./WebAuthnP256Type.js').P256Credential>} Credential ID, public key and raw credential
 * @throws {CreateCredentialError} If the user or the platform refuses, an option is malformed, or the credential is not P256
 * @example
 * ```javascript
 * import * as WebAuthnP256 from './crypto/WebAuthnP256/index.js';
 * const { id, publicKey } = await WebAuthnP256.createCredential({
 *   user: { name: 'alice@example.com' },
 * });
 * ```
 */
export async function createCredential({
	createFn = (options) => browser.navigator.credentials.create(options),
	...options
}) {
	try {
		const request = getCredentialCreationOptions(options);
		const raw =
			/** @type {import('./WebAuthnP256Type.js').AttestationCredential | null} */ (
				await createFn(request)
			);
		if (!raw) throw new Error("The platform returned no credential");
		return {
			id: raw.id,
			publicKey: parseAttestationPublicKey(
				new Uint8Array(raw.response.attestationObject),
			),
			raw,
		};
	} catch (error) {
		throw new CreateCredentialError("Failed to create credential", {
			cause: toError(error),
		});
	}
}
