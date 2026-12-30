/**
 * Factory: Verify signature against public key
 *
 * The factory itself does not throw. The returned function throws the errors of `deps.secp256k1Verify`.
 * The errors listed here are those of `Secp256k1.verify`.
 *
 * @see https://voltaire.tevm.sh/primitives/public-key for PublicKey documentation
 * @param {Object} deps - Crypto dependencies
 * @param {(signature: import('../../crypto/Secp256k1/SignatureType.js').Secp256k1SignatureType, hash: import('../Hash/BrandedHash.js').BrandedHash, publicKey: import('../../crypto/Secp256k1/Secp256k1PublicKeyType.js').Secp256k1PublicKeyType) => boolean} deps.secp256k1Verify - Secp256k1 signature verification function (expects 64-byte public key)
 * @returns {(publicKey: import('./PublicKeyType.js').PublicKeyType, hash: import('../Hash/BrandedHash.js').BrandedHash, signature: import('../../crypto/Secp256k1/SignatureType.js').Secp256k1SignatureType) => boolean} Function that verifies ECDSA signature
 * @throws {InvalidSignatureError} If the public key is not 64 bytes, or signature r or s is not 32 bytes
 *
 * @example
 * ```javascript
 * import { Verify } from './primitives/PublicKey/index.js';
 * import { verify as secp256k1Verify } from './crypto/Secp256k1/index.js';
 *
 * const verify = Verify({ secp256k1Verify });
 * const valid = verify(publicKey, hash, signature);
 * ```
 */
export function Verify({ secp256k1Verify }) {
	/**
	 * Verify signature against public key
	 *
	 * @param {import('./PublicKeyType.js').PublicKeyType} publicKey - Public key (64 bytes, uncompressed x,y)
	 * @param {import('../Hash/BrandedHash.js').BrandedHash} hash - Message hash
	 * @param {import('../../crypto/Secp256k1/SignatureType.js').Secp256k1SignatureType} signature - ECDSA signature
	 * @returns {boolean} True if signature is valid
	 *
	 * @example
	 * ```typescript
	 * import { Verify } from '@tevm/voltaire/PublicKey'
	 * import { verify as secp256k1Verify } from '@tevm/voltaire/Secp256k1'
	 *
	 * const verify = Verify({ secp256k1Verify })
	 * const valid = verify(pk, hash, sig)
	 * ```
	 */
	return function verify(publicKey, hash, signature) {
		return secp256k1Verify(signature, hash, /** @type {*} */ (publicKey));
	};
}
