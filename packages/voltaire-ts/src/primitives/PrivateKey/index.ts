// Export type definition
export type {
	PrivateKeyType,
	PrivateKeyType as BrandedPrivateKey,
} from "./PrivateKeyType.js";

// Import crypto dependencies
import { sign as secp256k1Sign } from "../../crypto/Secp256k1/sign.js";

// Import all functions
import { from } from "./from.js";
import { fromBytes } from "./fromBytes.js";
import { Sign } from "./sign.js";
import { toAddress as _toAddress } from "./toAddress.js";
import { toHex as _toHex } from "./toHex.js";
import { toPublicKey as _toPublicKey } from "./toPublicKey.js";

// Export constructors (no wrapper needed)
// Export factories (tree-shakeable)
export { from, fromBytes, Sign };

// Instantiate with crypto dependencies
const _sign = Sign({ secp256k1Sign });

// Export public wrapper functions
/**
 * Validate a private key hex string and return it as lowercase hex with a 0x prefix
 *
 * @see https://voltaire.tevm.sh/primitives/private-key for PrivateKey documentation
 * @param privateKey - Private key hex string (32 bytes, 0x prefix optional)
 * @returns Lowercase hex string with 0x prefix
 * @throws {InvalidFormatError} If hex string format is invalid
 * @throws {InvalidLengthError} If hex is not 32 bytes
 * @throws {InvalidRangeError} If private key is out of range [1, n-1]
 *
 * @example
 * ```typescript
 * import * as PrivateKey from './primitives/PrivateKey/index.js';
 *
 * const hex = PrivateKey.toHex("0x1234...");
 * ```
 */
export function toHex(privateKey: string): string {
	return _toHex.call(from(privateKey));
}

/**
 * Derive public key from a private key hex string
 *
 * @see https://voltaire.tevm.sh/primitives/private-key for PrivateKey documentation
 * @param privateKey - Private key hex string (32 bytes, 0x prefix optional)
 * @returns Public key (uncompressed 64 bytes)
 * @throws {InvalidFormatError} If hex string format is invalid
 * @throws {InvalidLengthError} If hex is not 32 bytes
 * @throws {InvalidRangeError} If private key is out of range [1, n-1]
 *
 * @example
 * ```typescript
 * import * as PrivateKey from './primitives/PrivateKey/index.js';
 *
 * const publicKey = PrivateKey.toPublicKey("0x1234...");
 * console.log(publicKey.length); // 64
 * ```
 */
export function toPublicKey(privateKey: string) {
	return _toPublicKey.call(from(privateKey));
}

/**
 * Derive Ethereum address from a private key hex string
 *
 * @see https://voltaire.tevm.sh/primitives/private-key for PrivateKey documentation
 * @param privateKey - Private key hex string (32 bytes, 0x prefix optional)
 * @returns Ethereum address (20 bytes)
 * @throws {InvalidFormatError} If hex string format is invalid
 * @throws {InvalidLengthError} If hex is not 32 bytes
 * @throws {InvalidRangeError} If private key is out of range [1, n-1]
 *
 * @example
 * ```typescript
 * import * as PrivateKey from './primitives/PrivateKey/index.js';
 *
 * const address = PrivateKey.toAddress("0x1234...");
 * console.log(address.length); // 20
 * ```
 */
export function toAddress(privateKey: string) {
	return _toAddress.call(from(privateKey));
}

/**
 * Sign a message hash with a private key hex string
 *
 * Uses deterministic ECDSA (RFC 6979) on the secp256k1 curve.
 *
 * @see https://voltaire.tevm.sh/primitives/private-key for PrivateKey documentation
 * @param privateKey - Private key hex string (32 bytes, 0x prefix optional)
 * @param hash - 32-byte message hash to sign
 * @returns ECDSA signature with r, s, v
 * @throws {InvalidFormatError} If hex string format is invalid
 * @throws {InvalidLengthError} If hex is not 32 bytes
 * @throws {InvalidRangeError} If private key is out of range [1, n-1]
 * @throws {CryptoError} If the hash is not 32 bytes, or signing fails
 *
 * @example
 * ```typescript
 * import * as Hash from './primitives/Hash/index.js';
 * import * as PrivateKey from './primitives/PrivateKey/index.js';
 *
 * const hash = Hash.keccak256String("Hello!");
 * const signature = PrivateKey.sign("0x1234...", hash);
 * ```
 */
export function sign(
	privateKey: string,
	hash: import("../Hash/HashType.js").HashType,
) {
	return _sign(from(privateKey), hash);
}

// Export internal functions (tree-shakeable)
export { _sign, _toAddress, _toHex, _toPublicKey };

// Export as namespace (convenience)
export const PrivateKey = {
	from,
	fromBytes,
	toHex,
	toPublicKey,
	toAddress,
	sign,
};

// Default export for dynamic imports
export default PrivateKey;
