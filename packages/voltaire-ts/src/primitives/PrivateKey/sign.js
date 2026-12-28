/**
 * Factory: Sign a message hash with private key
 *
 * The factory itself does not throw. The returned function throws the errors of `deps.secp256k1Sign`.
 * The errors listed here are those of `Secp256k1.sign`.
 *
 * @see https://voltaire.tevm.sh/primitives/private-key for PrivateKey documentation
 * @param {Object} deps - Crypto dependencies
 * @param {(messageHash: import('../Hash/HashType.js').HashType, privateKey: import('./PrivateKeyType.js').PrivateKeyType) => import('../../crypto/Secp256k1/SignatureType.js').Secp256k1SignatureType} deps.secp256k1Sign - Secp256k1 signing function
 * @returns {(privateKey: import('./PrivateKeyType.js').PrivateKeyType, hash: import('../Hash/HashType.js').HashType) => import('../../crypto/Secp256k1/SignatureType.js').Secp256k1SignatureType} Function that creates ECDSA signature
 * @throws {InvalidPrivateKeyError} If the private key is not 32 bytes or is zero
 * @throws {CryptoError} If the hash is not 32 bytes, or signing fails
 *
 * @example
 * ```javascript
 * import { Sign } from './primitives/PrivateKey/index.js';
 * import { sign as secp256k1Sign } from './crypto/Secp256k1/index.js';
 *
 * const sign = Sign({ secp256k1Sign });
 * const signature = sign(privateKey, hash);
 * ```
 */
export function Sign({ secp256k1Sign }) {
	/**
	 * Sign a message hash with private key
	 *
	 * @param {import('./PrivateKeyType.js').PrivateKeyType} privateKey - Private key (32 bytes)
	 * @param {import('../Hash/HashType.js').HashType} hash - Message hash to sign
	 * @returns {import('../../crypto/Secp256k1/SignatureType.js').Secp256k1SignatureType} ECDSA signature with r, s, v
	 *
	 * @example
	 * ```typescript
	 * import { Sign } from '@tevm/voltaire/PrivateKey'
	 * import { sign as secp256k1Sign } from '@tevm/voltaire/Secp256k1'
	 *
	 * const sign = Sign({ secp256k1Sign })
	 * const sig = sign(pk, hash)
	 * ```
	 */
	return function sign(privateKey, hash) {
		return secp256k1Sign(hash, privateKey);
	};
}
