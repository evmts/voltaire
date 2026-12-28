import { p256 } from "@noble/curves/nist.js";
import { Hash } from "../../primitives/Hash/index.js";
import { fromBytes } from "../../primitives/Hex/fromBytes.js";
import { SIGNATURE_COMPONENT_SIZE } from "../P256/constants.js";
import { browser } from "./browser.js";
import { SignCredentialError } from "./errors.js";
import { getCredentialRequestOptions } from "./getCredentialRequestOptions.js";
import { toError } from "./toError.js";
import { toMetadata } from "./toMetadata.js";

// Strict, so encoding the string again yields the bytes that were signed.
const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });

/**
 * Sign a challenge with a WebAuthn credential
 *
 * Prompts the user. The authenticator signs `metadata`, which contains the
 * challenge, and not the challenge itself. Verify with `WebAuthnP256.verify` or
 * a contract that understands WebAuthn; `P256.verify` over the challenge fails.
 *
 * @see https://voltaire.tevm.sh/crypto/webauthn-p256 for WebAuthnP256 documentation
 * @since 0.8.0
 * @param {import('./WebAuthnP256Type.js').SignOptions} options - Challenge and credential
 * @returns {Promise<import('./WebAuthnP256Type.js').SignResult>} Low-s signature, signed metadata and raw credential
 * @throws {SignCredentialError} If the user or the platform refuses, or an option or the response is malformed
 * @example
 * ```javascript
 * import * as WebAuthnP256 from './crypto/WebAuthnP256/index.js';
 * const { metadata, signature } = await WebAuthnP256.sign({
 *   challenge: '0xdeadbeef',
 *   credentialId: credential.id,
 * });
 * ```
 */
export async function sign({
	getFn = (options) => browser.navigator.credentials.get(options),
	...options
}) {
	try {
		const request = getCredentialRequestOptions(options);
		const raw =
			/** @type {import('./WebAuthnP256Type.js').AssertionCredential | null} */ (
				await getFn(request)
			);
		if (!raw) throw new Error("The platform returned no credential");
		const { response } = raw;
		return {
			id: raw.id,
			metadata: toMetadata(
				fromBytes(new Uint8Array(response.authenticatorData)),
				decoder.decode(response.clientDataJSON),
				request.publicKey.userVerification,
			),
			signature: parseDerSignature(new Uint8Array(response.signature)),
			raw,
		};
	} catch (error) {
		throw new SignCredentialError("Failed to sign with credential", {
			cause: toError(error),
		});
	}
}

/**
 * Convert an ASN.1 DER ECDSA signature to low-s `{ r, s }`.
 *
 * @param {Uint8Array} der
 * @returns {import('../P256/P256SignatureType.js').P256SignatureType}
 */
function parseDerSignature(der) {
	const parsed = p256.Signature.fromBytes(der, "der");
	const low = parsed.hasHighS()
		? new p256.Signature(parsed.r, p256.Point.Fn.neg(parsed.s))
		: parsed;
	const bytes = low.toBytes("compact");
	return {
		r: Hash.from(bytes.slice(0, SIGNATURE_COMPONENT_SIZE)),
		s: Hash.from(bytes.slice(SIGNATURE_COMPONENT_SIZE)),
	};
}
