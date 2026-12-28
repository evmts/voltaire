import { derivePublicKey } from "./derivePublicKey.js";
import { randomPrivateKey } from "./randomPrivateKey.js";

/**
 * Generate a new secp256k1 key pair
 *
 * @see https://voltaire.tevm.sh/crypto/secp256k1 for Secp256k1 documentation
 * @returns {{ privateKey: Uint8Array, publicKey: Uint8Array }} Key pair with 32-byte private key and 64-byte uncompressed public key (no 0x04 prefix)
 * @throws {Secp256k1Error} If crypto.getRandomValues is not available or private key generation fails
 *
 * @example
 * ```javascript
 * import { Secp256k1 } from './crypto/Secp256k1/index.js';
 * const { privateKey, publicKey } = Secp256k1.createKeyPair();
 * ```
 */
export function createKeyPair() {
	const privateKey = randomPrivateKey();
	const publicKey = derivePublicKey(
		/** @type {import('../../primitives/PrivateKey/PrivateKeyType.js').PrivateKeyType} */ (
			privateKey
		),
	);
	return { privateKey, publicKey };
}
