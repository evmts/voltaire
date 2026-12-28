/**
 * WebCryptoP256 - P-256 keys held by the platform's Web Crypto API
 *
 * Use this module when the private key must stay out of JavaScript memory. Use
 * `P256` when you hold the key bytes yourself. Both share the same public key
 * and signature formats, so either one can verify the other's signatures.
 *
 * @see https://voltaire.tevm.sh/crypto/webcrypto-p256
 * @module
 */
export { createKeyPair } from "./createKeyPair.js";
export { createKeyPairECDH } from "./createKeyPairECDH.js";
export { InvalidPrivateKeyAlgorithmError } from "./errors.js";
export { getSharedSecret } from "./getSharedSecret.js";
export { sign } from "./sign.js";
export { verify } from "./verify.js";
export type {
	CreateKeyPairOptions,
	GetSharedSecretOptions,
	SignOptions,
	VerifyOptions,
	WebCryptoP256KeyPair,
} from "./WebCryptoP256Type.js";
