import { secp256k1 } from "@noble/curves/secp256k1.js";
import type { PublicKeyType } from "../PublicKey/PublicKeyType.js";
import type { PrivateKeyType } from "./PrivateKeyType.js";

/**
 * Derive public key from private key
 *
 * @see https://voltaire.tevm.sh/primitives/private-key for PrivateKey documentation
 * @param this - Private key
 * @returns Public key (uncompressed 64 bytes)
 * @throws {Error} If the private key is not 32 bytes or is out of range [1, n-1]
 *
 * @example
 * ```typescript
 * const publicKey = PrivateKey._toPublicKey.call(pk);
 * ```
 */
export function toPublicKey(this: PrivateKeyType): PublicKeyType {
	// Get uncompressed public key (65 bytes with 0x04 prefix)
	const fullKey = secp256k1.getPublicKey(this, false);
	// Remove 0x04 prefix to get 64 bytes
	return fullKey.slice(1) as PublicKeyType;
}
