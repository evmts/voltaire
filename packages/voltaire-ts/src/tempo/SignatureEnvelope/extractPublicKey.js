import { recoverPublicKeyFromHash } from "../../crypto/Secp256k1/recoverPublicKeyFromHash.js";
import { getKeychainPayload } from "./getKeychainPayload.js";

/**
 * Get the public key that made a signature
 *
 * Recovers a secp256k1 key from the payload. P256 and WebAuthn signatures carry
 * their key, which this function returns without verifying the signature. For a
 * keychain signature, this is the access key.
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {{ payload: import('../../primitives/Hash/HashType.js').HashType, signature: import('./SignatureEnvelopeType.js').SignatureEnvelopeType }} options - Sign payload of the transaction or authorization, and its signature
 * @returns {Uint8Array} 64-byte `x || y` public key
 * @throws {InvalidSignatureError} If secp256k1 recovery fails
 * @example
 * ```javascript
 * import { SignatureEnvelope } from '@tevm/voltaire/tempo';
 * const publicKey = SignatureEnvelope.extractPublicKey({ payload, signature });
 * ```
 */
export function extractPublicKey({ payload, signature }) {
	switch (signature.type) {
		case "secp256k1":
			return recoverPublicKeyFromHash(signature.signature, payload);
		case "keychain":
			return extractPublicKey({
				payload:
					signature.version === "v1"
						? payload
						: getKeychainPayload(payload, signature.userAddress),
				signature: signature.inner,
			});
		default:
			return signature.publicKey;
	}
}
