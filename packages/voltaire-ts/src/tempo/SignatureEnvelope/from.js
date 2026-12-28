import { assert } from "./assert.js";
import { deserialize } from "./deserialize.js";

/**
 * Create a signature envelope
 *
 * Accepts what the signers in this package return. `Secp256k1.sign` gives a
 * complete input. Add `publicKey` to the result of `P256.sign` or
 * `WebAuthnP256.sign`. A `prehash` that is not given is false, and a keychain
 * `version` that is not given is `v2`. A `v` of 0 or 1 becomes 27 or 28.
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {import('./SignatureEnvelopeType.js').SignatureEnvelopeInput} value - Encoded signature, secp256k1 signature or envelope fields
 * @returns {import('./SignatureEnvelopeType.js').SignatureEnvelopeType} Signature envelope
 * @throws {InvalidFormatError} If the type, version or recovery value is unknown
 * @throws {InvalidLengthError} If a field has the wrong size
 * @throws {DecodingError} If encoded input is malformed
 * @example
 * ```javascript
 * import { SignatureEnvelope } from '@tevm/voltaire/tempo';
 * const envelope = SignatureEnvelope.from({ inner: { signature }, userAddress });
 * ```
 */
export function from(value) {
	if (value instanceof Uint8Array) return deserialize(value);
	const envelope = resolve(value);
	assert(envelope);
	return envelope;
}

/**
 * @param {Exclude<import('./SignatureEnvelopeType.js').SignatureEnvelopeInput, Uint8Array>} value
 * @returns {import('./SignatureEnvelopeType.js').SignatureEnvelopeType}
 */
function resolve(value) {
	if ("r" in value) return toSecp256k1(value);
	if ("inner" in value) {
		return {
			type: "keychain",
			inner:
				/** @type {import('./SignatureEnvelopeType.js').PrimitiveEnvelope} */ (
					from(value.inner)
				),
			userAddress: value.userAddress,
			version: value.version ?? "v2",
		};
	}
	if ("metadata" in value) {
		const { authenticatorData, clientDataJSON } = value.metadata;
		return {
			type: "webAuthn",
			metadata: { authenticatorData, clientDataJSON },
			publicKey: value.publicKey,
			signature: value.signature,
		};
	}
	if ("publicKey" in value) {
		return {
			type: "p256",
			prehash: value.prehash ?? false,
			publicKey: value.publicKey,
			signature: value.signature,
		};
	}
	return toSecp256k1(value.signature);
}

/**
 * @param {import('../../crypto/Secp256k1/SignatureType.js').Secp256k1SignatureType} signature
 * @returns {import('./SignatureEnvelopeType.js').PrimitiveEnvelope}
 */
function toSecp256k1(signature) {
	const v = signature?.v;
	return {
		type: "secp256k1",
		signature: v === 0 || v === 1 ? { ...signature, v: v + 27 } : signature,
	};
}
