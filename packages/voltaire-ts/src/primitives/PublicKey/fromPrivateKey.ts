import { secp256k1 } from "@noble/curves/secp256k1.js";
import type { PrivateKeyType } from "../PrivateKey/PrivateKeyType.js";
import type { PublicKeyType } from "./PublicKeyType.js";

/**
 * Derive public key from private key
 *
 * @see https://voltaire.tevm.sh/primitives/public-key for PublicKey documentation
 * @param privateKey - Private key
 * @returns Public key (64 bytes uncompressed)
 * @throws {Error} If the private key is not 32 bytes or is out of range [1, n-1]
 *
 * @example
 * ```typescript
 * const publicKey = PublicKey.fromPrivateKey(pk);
 * ```
 */
export function fromPrivateKey(privateKey: PrivateKeyType): PublicKeyType {
	// Get uncompressed public key (65 bytes with 0x04 prefix)
	const fullKey = secp256k1.getPublicKey(privateKey, false);
	// Remove 0x04 prefix to get 64 bytes
	return fullKey.slice(1) as PublicKeyType;
}
