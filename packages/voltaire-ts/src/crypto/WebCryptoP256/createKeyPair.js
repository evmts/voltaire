import { generateKeyPair } from "./generateKeyPair.js";

/**
 * Create an ECDSA P256 key pair for signing
 *
 * The private key is a `CryptoKey`. By default its bytes cannot be exported, so
 * a script that runs in the page can use the key but cannot copy it.
 *
 * @see https://voltaire.tevm.sh/crypto/webcrypto-p256 for WebCryptoP256 documentation
 * @since 0.8.0
 * @param {import('./WebCryptoP256Type.js').CreateKeyPairOptions} [options] - Key options
 * @returns {Promise<import('./WebCryptoP256Type.js').WebCryptoP256KeyPair>} Private key handle and 64-byte public key
 * @throws {DOMException} If the platform refuses to create the key
 * @example
 * ```javascript
 * import * as WebCryptoP256 from './crypto/WebCryptoP256/index.js';
 * const { privateKey, publicKey } = await WebCryptoP256.createKeyPair();
 * ```
 */
export function createKeyPair(options = {}) {
	return generateKeyPair(
		"ECDSA",
		["sign", "verify"],
		options.extractable ?? false,
	);
}
