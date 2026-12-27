import { p256 } from "@noble/curves/nist.js";
import { PRIVATE_KEY_SIZE, PUBLIC_KEY_SIZE } from "./constants.js";
import {
	InvalidPrivateKeyError,
	InvalidPublicKeyError,
	P256Error,
} from "./errors.js";
import { validatePrivateKey } from "./validatePrivateKey.js";
import { validatePublicKey } from "./validatePublicKey.js";

/**
 * Perform ECDH key exchange
 *
 * Computes shared secret from your private key and their public key.
 * Returns the x-coordinate of the shared point.
 *
 * @see https://voltaire.tevm.sh/crypto for crypto documentation
 * @since 0.0.0
 * @param {import('./P256PrivateKeyType.js').P256PrivateKeyType} privateKey - Your 32-byte private key
 * @param {import('./P256PublicKeyType.js').P256PublicKeyType} publicKey - Their 64-byte uncompressed public key
 * @returns {Uint8Array} 32-byte shared secret
 * @throws {InvalidPrivateKeyError} If private key is invalid
 * @throws {InvalidPublicKeyError} If public key has the wrong length, is the point at infinity, has a coordinate >= p, or is not on the curve
 * @throws {P256Error} If ECDH computation fails
 * @example
 * ```javascript
 * import * as P256 from './crypto/P256/index.js';
 * const myPrivateKey = new Uint8Array(32);
 * const theirPublicKey = P256.derivePublicKey(theirPrivateKey);
 * const sharedSecret = P256.ecdh(myPrivateKey, theirPublicKey);
 * ```
 */
export function ecdh(privateKey, publicKey) {
	if (privateKey.length !== PRIVATE_KEY_SIZE) {
		throw new InvalidPrivateKeyError(
			`Private key must be ${PRIVATE_KEY_SIZE} bytes, got ${privateKey.length}`,
		);
	}
	if (!validatePrivateKey(privateKey)) {
		throw new InvalidPrivateKeyError("Private key must be in range [1, n-1]");
	}

	if (publicKey.length !== PUBLIC_KEY_SIZE) {
		throw new InvalidPublicKeyError(
			`Public key must be ${PUBLIC_KEY_SIZE} bytes, got ${publicKey.length}`,
		);
	}

	// Full public-key validation (SEC 1 3.2.2.1): blocks invalid-curve and
	// point-at-infinity attacks before the private key touches the point.
	if (!validatePublicKey(publicKey)) {
		throw new InvalidPublicKeyError(
			"Public key is not a valid point on the P256 curve",
		);
	}

	try {
		// Add 0x04 prefix for uncompressed public key
		const fullPublicKey = new Uint8Array(65);
		fullPublicKey[0] = 0x04;
		fullPublicKey.set(publicKey, 1);

		const shared = p256.getSharedSecret(privateKey, fullPublicKey);
		try {
			// Return x-coordinate only (standard ECDH)
			return shared.slice(1, 33);
		} finally {
			shared.fill(0);
		}
	} catch (error) {
		throw new P256Error(`ECDH failed: ${error}`);
	}
}
