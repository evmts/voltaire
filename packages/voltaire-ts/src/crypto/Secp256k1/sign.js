import { secp256k1 } from "@noble/curves/secp256k1.js";
import {
	CryptoError,
	InvalidPrivateKeyError,
} from "../../primitives/errors/index.js";
import { Hash } from "../../primitives/Hash/index.js";
import { constantTimeIsZero } from "../ConstantTime/constantTimeIsZero.js";

/**
 * @typedef {Object} SignOptions
 * @property {Uint8Array | boolean} [extraEntropy] - Extra entropy for non-deterministic signing.
 *   Pass `true` to use random bytes, or a Uint8Array (32 bytes) for custom entropy.
 *   When not provided, uses deterministic RFC 6979 signing.
 */

/**
 * Sign a message hash with a private key
 *
 * Uses deterministic ECDSA (RFC 6979) for signature generation by default.
 * Returns signature with Ethereum-compatible v value (27 or 28).
 *
 * @see https://voltaire.tevm.sh/crypto for crypto documentation
 * @since 0.0.0
 * @param {import('../../primitives/Hash/index.js').HashType} messageHash - 32-byte message hash to sign
 * @param {import('../../primitives/PrivateKey/PrivateKeyType.js').PrivateKeyType} privateKey - 32-byte private key
 * @param {SignOptions} [options] - Signing options
 * @returns {import('./SignatureType.js').Secp256k1SignatureType} ECDSA signature with r, s, v components
 * @throws {InvalidPrivateKeyError} If private key is invalid
 * @throws {CryptoError} If signing fails
 * @example
 * ```javascript
 * import * as Secp256k1 from './crypto/Secp256k1/index.js';
 * import * as Hash from './primitives/Hash/index.js';
 * import * as PrivateKey from './primitives/PrivateKey/index.js';
 * const messageHash = Hash.keccak256String('Hello!');
 * const privateKey = PrivateKey.from(new Uint8Array(32));
 * // Deterministic (RFC 6979)
 * const signature = Secp256k1.sign(messageHash, privateKey);
 * // With extra entropy for added randomness
 * const sig2 = Secp256k1.sign(messageHash, privateKey, { extraEntropy: true });
 * ```
 */
export function sign(messageHash, privateKey, options = {}) {
	// Validate message hash length
	if (messageHash.length !== 32) {
		throw new CryptoError(
			`Message hash must be 32 bytes, got ${messageHash.length}`,
			{
				code: "INVALID_HASH_LENGTH",
				context: { hashLength: messageHash.length, expected: 32 },
				docsPath: "/crypto/secp256k1/sign#error-handling",
			},
		);
	}
	// Validate private key length
	if (privateKey.length !== 32) {
		throw new InvalidPrivateKeyError("Private key must be 32 bytes", {
			code: "PRIVATE_KEY_INVALID_LENGTH",
			docsPath: "/crypto/secp256k1/sign#error-handling",
		});
	}
	// Validate private key is not zero
	const isZero = constantTimeIsZero(privateKey);
	if (isZero) {
		throw new InvalidPrivateKeyError("Private key cannot be zero", {
			code: "PRIVATE_KEY_ZERO",
			docsPath: "/crypto/secp256k1/sign#error-handling",
		});
	}

	try {
		/** @type {{ prehash: boolean; format: "recovered"; extraEntropy?: Uint8Array | boolean }} */
		const signOptions = { prehash: false, format: "recovered" };
		if (options.extraEntropy !== undefined) {
			signOptions.extraEntropy = options.extraEntropy;
		}

		// Sign directly in recovered format ([recovery(1), r(32), s(32)]) in one ECC op
		const sigRecovered = secp256k1.sign(messageHash, privateKey, signOptions);
		const recoveryBit = sigRecovered[0] ?? 0;
		const r = sigRecovered.slice(1, 33);
		const s = sigRecovered.slice(33, 65);
		const v = 27 + recoveryBit;

		return { r: Hash.from(r), s: Hash.from(s), v };
	} catch (error) {
		throw new CryptoError(`Signing failed: ${error}`, {
			code: "SECP256K1_SIGN_FAILED",
			context: { messageHash, privateKeyLength: privateKey.length },
			docsPath: "/crypto/secp256k1/sign#error-handling",
			cause: error instanceof Error ? error : undefined,
		});
	}
}
