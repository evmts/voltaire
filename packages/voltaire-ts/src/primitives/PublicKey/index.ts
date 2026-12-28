// Export type definition
export type { PublicKeyType } from "./PublicKeyType.js";

import type { Secp256k1SignatureType } from "../../crypto/Secp256k1/SignatureType.js";
// Import crypto dependencies
import { verify as secp256k1Verify } from "../../crypto/Secp256k1/verify.js";

import { compress as _compress } from "./compress.js";
import { decompress as _decompress } from "./decompress.js";
// Import all functions
import { from } from "./from.js";
import { fromPrivateKey } from "./fromPrivateKey.js";
import { isCompressed as _isCompressed } from "./isCompressed.js";
import { toAddress as _toAddress } from "./toAddress.js";
import { toHex as _toHex } from "./toHex.js";
import { Verify } from "./verify.js";

// Export constructors
// Export factories (tree-shakeable)
export { from, fromPrivateKey, Verify };

// Instantiate with crypto dependencies
const _verify = Verify({ secp256k1Verify });

// Export public wrapper functions
/**
 * Validate a public key hex string and return it as lowercase hex with a 0x prefix
 *
 * @see https://voltaire.tevm.sh/primitives/public-key for PublicKey documentation
 * @param publicKey - Public key hex string (64 bytes uncompressed, 0x prefix optional)
 * @returns Lowercase hex string with 0x prefix
 * @throws {InvalidFormatError} If hex string format is invalid, or the key is not a point on the secp256k1 curve
 * @throws {InvalidLengthError} If hex is not 64 bytes
 *
 * @example
 * ```typescript
 * import * as PublicKey from './primitives/PublicKey/index.js';
 *
 * const hex = PublicKey.toHex("0x1234...");
 * ```
 */
export function toHex(publicKey: string): string {
	return _toHex.call(from(publicKey));
}

/**
 * Derive Ethereum address from a public key hex string
 *
 * @see https://voltaire.tevm.sh/primitives/public-key for PublicKey documentation
 * @param publicKey - Public key hex string (64 bytes uncompressed, 0x prefix optional)
 * @returns Ethereum address (20 bytes)
 * @throws {InvalidFormatError} If hex string format is invalid, or the key is not a point on the secp256k1 curve
 * @throws {InvalidLengthError} If hex is not 64 bytes
 *
 * @example
 * ```typescript
 * import * as PublicKey from './primitives/PublicKey/index.js';
 *
 * const address = PublicKey.toAddress("0x1234...");
 * console.log(address.length); // 20
 * ```
 */
export function toAddress(publicKey: string) {
	return _toAddress.call(from(publicKey));
}

/**
 * Verify a secp256k1 signature against a public key hex string
 *
 * The function reads the `r`, `s` and `v` properties of the signature, as returned by `PrivateKey.sign`.
 * A `SignatureType` value has no `r` or `s` property, so it causes a TypeError.
 *
 * @see https://voltaire.tevm.sh/primitives/public-key for PublicKey documentation
 * @param publicKey - Public key hex string (64 bytes uncompressed, 0x prefix optional)
 * @param hash - 32-byte message hash that was signed
 * @param signature - ECDSA signature with 32-byte r, 32-byte s, and v of 27 or 28
 * @returns True if signature is valid. False if it does not match, s is above n/2, v is not 27 or 28, or the hash is not 32 bytes
 * @throws {InvalidFormatError} If hex string format is invalid, or the key is not a point on the secp256k1 curve
 * @throws {InvalidLengthError} If hex is not 64 bytes
 * @throws {InvalidSignatureError} If signature r or s is not 32 bytes
 * @throws {TypeError} If signature has no r or s property
 *
 * @example
 * ```typescript
 * import * as Hash from './primitives/Hash/index.js';
 * import * as PrivateKey from './primitives/PrivateKey/index.js';
 * import * as PublicKey from './primitives/PublicKey/index.js';
 *
 * const hash = Hash.keccak256String("Hello!");
 * const signature = PrivateKey.sign(privateKeyHex, hash);
 * // The cast is needed because the parameter is declared as SignatureType
 * const valid = PublicKey.verify(publicKeyHex, hash, signature as never);
 * ```
 */
export function verify(
	publicKey: string,
	hash: import("../Hash/BrandedHash.js").BrandedHash,
	signature: import("../Signature/SignatureType.js").SignatureType,
): boolean {
	return _verify(
		from(publicKey),
		hash,
		signature as unknown as Secp256k1SignatureType,
	);
}

/**
 * Compress a public key from 64 bytes (uncompressed) to 33 bytes (compressed)
 *
 * Compressed format: prefix (1 byte) + x-coordinate (32 bytes)
 * Prefix is 0x02 if y is even, 0x03 if y is odd
 *
 * Compressed keys are preferred for storage and transmission due to smaller size.
 * Uncompressed keys are needed by some legacy systems.
 *
 * @see https://voltaire.tevm.sh/primitives/public-key for PublicKey documentation
 * @param publicKey - Public key (hex string or 64 bytes)
 * @returns Compressed public key (33 bytes)
 * @throws {InvalidLengthError} If public key is not 64 bytes
 * @throws {InvalidFormatError} If a hex string has an invalid format, or its key is not a point on the secp256k1 curve
 *
 * @example
 * ```typescript
 * import * as PublicKey from './primitives/PublicKey/index.js';
 *
 * const compressed = PublicKey.compress("0x1234...");
 * console.log(compressed.length); // 33
 * ```
 */
export function compress(publicKey: string | Uint8Array): Uint8Array {
	const pk =
		typeof publicKey === "string"
			? from(publicKey)
			: (publicKey as unknown as import("./PublicKeyType.js").PublicKeyType);
	return _compress(pk);
}

/**
 * Decompress a public key from 33 bytes (compressed) to 64 bytes (uncompressed)
 *
 * Solves the curve equation y² = x³ + 7 mod p and chooses y based on prefix parity.
 *
 * @see https://voltaire.tevm.sh/primitives/public-key for PublicKey documentation
 * @param compressed - Compressed public key (33 bytes with 0x02/0x03 prefix)
 * @returns Uncompressed public key (64 bytes)
 * @throws {Error} If compressed format is invalid
 *
 * @example
 * ```typescript
 * import * as PublicKey from './primitives/PublicKey/index.js';
 *
 * const uncompressed = PublicKey.decompress(compressed);
 * console.log(uncompressed.length); // 64
 * ```
 */
export function decompress(
	compressed: Uint8Array,
): import("./PublicKeyType.js").PublicKeyType {
	return _decompress(compressed);
}

/**
 * Check if a public key is in compressed format
 *
 * Returns true for 33 bytes with 0x02/0x03 prefix, false otherwise
 *
 * @see https://voltaire.tevm.sh/primitives/public-key for PublicKey documentation
 * @param bytes - Public key bytes
 * @returns True if compressed format
 * @throws {never}
 *
 * @example
 * ```typescript
 * import * as PublicKey from './primitives/PublicKey/index.js';
 *
 * const isComp = PublicKey.isCompressed(bytes);
 * ```
 */
export function isCompressed(bytes: Uint8Array): boolean {
	return _isCompressed(bytes);
}

// Export internal functions (tree-shakeable)
export { _compress, _decompress, _isCompressed, _toAddress, _toHex, _verify };

// Export as namespace (convenience)
export const PublicKey = {
	from,
	fromPrivateKey,
	toHex,
	toAddress,
	verify,
	compress,
	decompress,
	isCompressed,
};
