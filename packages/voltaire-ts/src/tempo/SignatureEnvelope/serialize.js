import { concatBytes } from "../codec.js";
import { assert } from "./assert.js";
import { TYPE_BYTE } from "./constants.js";
import { encodeWebAuthnData } from "./encodeWebAuthnData.js";

/**
 * Encode a signature the way Tempo transactions carry it
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @see https://tempo.com/docs/protocol/transactions/spec-tempo-transaction/
 * @since 0.8.0
 * @param {import('./SignatureEnvelopeType.js').SignatureEnvelopeType} envelope - Signature envelope
 * @returns {Uint8Array} 65 bytes for secp256k1, otherwise a type byte and its fields
 * @throws {InvalidFormatError} If the type, version or recovery value is unknown
 * @throws {InvalidLengthError} If a field has the wrong size
 * @example
 * ```javascript
 * import { SignatureEnvelope } from '@tevm/voltaire/tempo';
 * const bytes = SignatureEnvelope.serialize({ type: 'secp256k1', signature });
 * ```
 */
export function serialize(envelope) {
	assert(envelope);
	switch (envelope.type) {
		case "secp256k1": {
			const { r, s, v } = envelope.signature;
			return concatBytes(r, s, Uint8Array.of(v < 27 ? v + 27 : v));
		}
		case "p256":
			return concatBytes(
				Uint8Array.of(TYPE_BYTE.p256),
				envelope.signature.r,
				envelope.signature.s,
				envelope.publicKey,
				Uint8Array.of(envelope.prehash ? 1 : 0),
			);
		case "webAuthn":
			return concatBytes(
				Uint8Array.of(TYPE_BYTE.webAuthn),
				encodeWebAuthnData(envelope.metadata),
				envelope.signature.r,
				envelope.signature.s,
				envelope.publicKey,
			);
		case "keychain":
			return concatBytes(
				Uint8Array.of(
					envelope.version === "v1"
						? TYPE_BYTE.keychainV1
						: TYPE_BYTE.keychainV2,
				),
				envelope.userAddress,
				serialize(envelope.inner),
			);
	}
}
