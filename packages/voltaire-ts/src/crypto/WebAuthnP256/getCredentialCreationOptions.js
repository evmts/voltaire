import { decodeUrlSafe } from "../../primitives/Base64/decodeUrlSafe.js";
import { hash as keccak256 } from "../Keccak256/hash.js";
import { browser } from "./browser.js";
import { toBytes } from "./toBytes.js";

const ALG_ES256 = -7;

/**
 * Build the options for `navigator.credentials.create`
 *
 * @see https://voltaire.tevm.sh/crypto/webauthn-p256 for WebAuthnP256 documentation
 * @since 0.8.0
 * @param {import('./WebAuthnP256Type.js').GetCredentialCreationOptions} options - Registration options
 * @returns {import('./WebAuthnP256Type.js').CredentialCreationRequest} Options that request an ES256 credential
 * @throws {InvalidFormatError} If a string challenge is not valid hex
 * @throws {DecodingError} If an excluded credential ID is not base64url
 * @example
 * ```javascript
 * import * as WebAuthnP256 from './crypto/WebAuthnP256/index.js';
 * const options = WebAuthnP256.getCredentialCreationOptions({
 *   rp: { id: 'example.com', name: 'Example' },
 *   user: { name: 'alice@example.com' },
 * });
 * const credential = await navigator.credentials.create(options);
 * ```
 */
export function getCredentialCreationOptions(options) {
	const { user } = options;
	return {
		publicKey: {
			attestation: options.attestation ?? "none",
			// `verify` requires user verification too unless told otherwise.
			authenticatorSelection: {
				userVerification: "required",
				...(options.authenticatorSelection ?? {
					residentKey: "preferred",
					requireResidentKey: false,
				}),
			},
			challenge: options.challenge
				? toBytes(options.challenge)
				: globalThis.crypto.getRandomValues(new Uint8Array(32)),
			...(options.excludeCredentialIds && {
				excludeCredentials: options.excludeCredentialIds.map((id) => ({
					id: toBytes(decodeUrlSafe(id)),
					type: /** @type {const} */ ("public-key"),
				})),
			}),
			...(options.extensions && { extensions: options.extensions }),
			pubKeyCredParams: [{ type: "public-key", alg: ALG_ES256 }],
			rp: options.rp ?? {
				id: browser.location.hostname,
				name: browser.document.title,
			},
			...(options.timeout !== undefined && { timeout: options.timeout }),
			user: {
				id: toBytes(user.id ?? keccak256(new TextEncoder().encode(user.name))),
				name: user.name,
				displayName: user.displayName ?? user.name,
			},
		},
	};
}
