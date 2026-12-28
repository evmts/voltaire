import { decodeUrlSafe } from "../../primitives/Base64/decodeUrlSafe.js";
import { equals } from "../../primitives/Bytes/equals.js";
import { verify as verifyP256 } from "../P256/verify.js";
import { hash as sha256 } from "../SHA256/hash.js";
import { decodeCbor } from "./decodeCbor.js";
import { toBytes } from "./toBytes.js";
import { toPayload } from "./toPayload.js";

const HEADER_SIZE = 37;
const FLAG = {
	userPresent: 0x01,
	userVerified: 0x04,
	backupEligible: 0x08,
	backedUp: 0x10,
	attestedCredential: 0x40,
	extensions: 0x80,
};

/**
 * Verify a WebAuthn signature over a challenge
 *
 * Follows the assertion checks in WebAuthn Level 3 section 7.2. A site that
 * authenticates users must pass `origin` and `rpId`: without them, this
 * function accepts an assertion the user made for another site. It does not
 * track the signature counter or reject assertions made in a cross-origin
 * iframe (`crossOrigin` in the client data).
 *
 * Accepts high-s signatures, as WebAuthn does. `sign` returns low-s ones.
 *
 * @see https://voltaire.tevm.sh/crypto/webauthn-p256 for WebAuthnP256 documentation
 * @see https://www.w3.org/TR/webauthn-3/#sctn-verifying-assertion
 * @since 0.8.0
 * @param {import('./WebAuthnP256Type.js').VerifyOptions} options - Challenge, public key, signature and signed metadata
 * @returns {boolean} True if the credential signed this challenge and every check passes
 * @throws {InvalidPublicKeyError} If the public key is not 64 bytes
 * @throws {InvalidFormatError} If the challenge or authenticator data is not valid hex
 * @example
 * ```javascript
 * import * as WebAuthnP256 from './crypto/WebAuthnP256/index.js';
 * const valid = WebAuthnP256.verify({
 *   challenge: '0xdeadbeef',
 *   metadata,
 *   origin: 'https://example.com',
 *   publicKey: credential.publicKey,
 *   rpId: 'example.com',
 *   signature,
 * });
 * ```
 */
export function verify(options) {
	const { metadata, publicKey, signature } = options;
	const authenticatorData = toBytes(metadata.authenticatorData);
	if (
		!isValidAuthenticatorData(
			authenticatorData,
			options.rpId,
			options.userVerification ?? "required",
		) ||
		!isValidClientData(
			metadata.clientDataJSON,
			toBytes(options.challenge),
			options.origin,
		)
	) {
		return false;
	}
	return verifyP256(
		signature,
		sha256(toPayload(authenticatorData, metadata.clientDataJSON)),
		publicKey,
	);
}

/**
 * @param {Uint8Array} data
 * @param {string | undefined} rpId
 * @param {import('./WebAuthnP256Type.js').UserVerification} userVerification
 * @returns {boolean}
 */
function isValidAuthenticatorData(data, rpId, userVerification) {
	if (data.length < HEADER_SIZE) return false;
	if (rpId !== undefined) {
		const expected = sha256(new TextEncoder().encode(rpId));
		if (!sameBytes(data.subarray(0, 32), expected)) return false;
	}
	const flags = /** @type {number} */ (data[32]);
	const has = (/** @type {number} */ flag) => (flags & flag) !== 0;
	if (!has(FLAG.userPresent)) return false;
	if (userVerification === "required" && !has(FLAG.userVerified)) return false;
	if (has(FLAG.backedUp) && !has(FLAG.backupEligible)) return false;
	// Only registration carries a credential.
	if (has(FLAG.attestedCredential)) return false;
	return has(FLAG.extensions)
		? isExtensionMap(data)
		: data.length === HEADER_SIZE;
}

/**
 * @param {Uint8Array} data
 * @returns {boolean}
 */
function isExtensionMap(data) {
	try {
		const { value, end } = decodeCbor(data, HEADER_SIZE);
		return value instanceof Map && end === data.length;
	} catch {
		return false;
	}
}

/**
 * @param {string} json
 * @param {Uint8Array} challenge
 * @param {string | readonly string[] | undefined} origin
 * @returns {boolean}
 */
function isValidClientData(json, challenge, origin) {
	try {
		const data = JSON.parse(json);
		if (data?.type !== "webauthn.get" || typeof data.challenge !== "string") {
			return false;
		}
		const origins = typeof origin === "string" ? [origin] : origin;
		if (origins && !origins.includes(data.origin)) return false;
		return sameBytes(decodeUrlSafe(data.challenge), challenge);
	} catch {
		// Not JSON, or the challenge is not base64url.
		return false;
	}
}

/**
 * @param {Uint8Array} a
 * @param {Uint8Array} b
 * @returns {boolean}
 */
function sameBytes(a, b) {
	return equals(
		/** @type {import('../../primitives/Bytes/BytesType.js').BytesType} */ (a),
		/** @type {import('../../primitives/Bytes/BytesType.js').BytesType} */ (b),
	);
}
