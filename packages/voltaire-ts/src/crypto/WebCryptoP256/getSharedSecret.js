import { SHARED_SECRET_SIZE } from "../P256/constants.js";
import { assertPrivateKey } from "./assertPrivateKey.js";
import { importPublicKey } from "./importPublicKey.js";

/**
 * Derive an ECDH shared secret
 *
 * Returns the x-coordinate of the shared point, the same bytes as `P256.ecdh`.
 * Pass it through a key derivation function before using it as a cipher key.
 *
 * @see https://voltaire.tevm.sh/crypto/webcrypto-p256 for WebCryptoP256 documentation
 * @since 0.8.0
 * @param {import('./WebCryptoP256Type.js').GetSharedSecretOptions} options - Your private key and their public key
 * @returns {Promise<Uint8Array>} 32-byte shared secret
 * @throws {InvalidPrivateKeyAlgorithmError} If the private key is not a P-256 ECDH key
 * @throws {InvalidPublicKeyError} If the public key is not 64 bytes or not on the curve
 * @example
 * ```javascript
 * import * as WebCryptoP256 from './crypto/WebCryptoP256/index.js';
 * const alice = await WebCryptoP256.createKeyPairECDH();
 * const bob = await WebCryptoP256.createKeyPairECDH();
 * const secret = await WebCryptoP256.getSharedSecret({
 *   privateKey: alice.privateKey,
 *   publicKey: bob.publicKey,
 * });
 * ```
 */
export async function getSharedSecret({ privateKey, publicKey }) {
	assertPrivateKey(privateKey, "ECDH", "WebCryptoP256.createKeyPairECDH");
	const bits = await globalThis.crypto.subtle.deriveBits(
		{ name: "ECDH", public: await importPublicKey(publicKey, "ECDH", []) },
		privateKey,
		SHARED_SECRET_SIZE * 8,
	);
	return new Uint8Array(bits);
}
