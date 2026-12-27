import { secp256k1 } from "@noble/curves/secp256k1.js";
import * as Keccak256 from "../../crypto/Keccak256/index.js";
import * as Secp256k1 from "../../crypto/Secp256k1/index.js";
import { compressPublicKey } from "./compressPublicKey.js";
import { computeViewTag } from "./computeViewTag.js";
import { PRIVATE_KEY_SIZE } from "./constants.js";
import { decompressPublicKey } from "./decompressPublicKey.js";
import { StealthAddressGenerationError } from "./errors.js";
import { parseMetaAddress } from "./parseMetaAddress.js";

/**
 * Generate stealth address from meta-address
 *
 * Implements ERC-5564 stealth address generation:
 * 1. Parse meta-address → spending + viewing public keys
 * 2. Compute shared secret: ECDH(ephemeralPrivKey, viewingPubKey)
 * 3. Hash shared secret: keccak256(sharedSecret)
 * 4. Derive view tag: first byte of hash
 * 5. Compute stealth pubkey: spendingPubKey + hash * G
 * 6. Derive stealth address from pubkey
 *
 * @see https://eips.ethereum.org/EIPS/eip-5564#stealth-address-generation
 * @see https://voltaire.tevm.sh/primitives/stealth-address for StealthAddress documentation
 * @since 0.0.0
 * @param {import('./StealthAddressType.js').StealthMetaAddress} metaAddress - 66-byte stealth meta-address
 * @param {Uint8Array} ephemeralPrivateKey - 32-byte ephemeral private key
 * @returns {import('./StealthAddressType.js').GenerateStealthAddressResult} Stealth address, ephemeral pubkey, view tag
 * @throws {StealthAddressGenerationError} If generation fails
 * @example
 * ```javascript
 * import * as StealthAddress from './primitives/StealthAddress/index.js';
 * import * as Secp256k1 from './crypto/Secp256k1/index.js';
 *
 * // Recipient publishes meta-address
 * const metaAddress = StealthAddress.generateMetaAddress(spendingPubKey, viewingPubKey);
 *
 * // Sender generates stealth address
 * const ephemeralPrivKey = new Uint8Array(32);
 * crypto.getRandomValues(ephemeralPrivKey);
 * const result = StealthAddress.generateStealthAddress(metaAddress, ephemeralPrivKey);
 *
 * console.log(result.stealthAddress); // 20-byte address
 * console.log(result.ephemeralPublicKey); // 33-byte compressed pubkey
 * console.log(result.viewTag); // 0-255
 * ```
 */
export function generateStealthAddress(metaAddress, ephemeralPrivateKey) {
	if (ephemeralPrivateKey.length !== PRIVATE_KEY_SIZE) {
		throw new StealthAddressGenerationError(
			`Ephemeral private key must be ${PRIVATE_KEY_SIZE} bytes, got ${ephemeralPrivateKey.length}`,
			{
				code: "INVALID_EPHEMERAL_PRIVATE_KEY_LENGTH",
				context: { actualLength: ephemeralPrivateKey.length },
			},
		);
	}

	try {
		// 1. Parse meta-address
		const { spendingPubKey, viewingPubKey } = parseMetaAddress(metaAddress);

		// 2. Derive ephemeral public key
		const ephemeralPublicKeyUncompressed = Secp256k1.derivePublicKey(
			/** @type {*} */ (ephemeralPrivateKey),
		);
		const ephemeralPublicKey =
			/** @type {import('./StealthAddressType.js').EphemeralPublicKey} */ (
				compressPublicKey(ephemeralPublicKeyUncompressed)
			);

		// 3. Compute shared secret per ERC-5564 Scheme ID 1:
		// 33-byte compressed SEC1 point S = p_ephemeral * P_view
		const sharedSecret = secp256k1.getSharedSecret(
			ephemeralPrivateKey,
			viewingPubKey,
			true,
		);

		// 4. Hash compressed shared secret: s_h = keccak256(compress(S))
		const hashedSecret = Keccak256.hash(sharedSecret);

		// 5. Compute view tag (first byte of s_h)
		const viewTag = computeViewTag(hashedSecret);

		// 6. Compute stealth point: hashedSecret * G
		const stealthPoint = Secp256k1.scalarMultiply(hashedSecret);

		// 7. Decompress spending public key for point addition
		const spendingPubKeyUncompressed = decompressPublicKey(spendingPubKey);

		// 8. Compute stealth public key: spendingPubKey + stealthPoint
		const stealthPubKey = Secp256k1.addPoints(
			/** @type {*} */ (spendingPubKeyUncompressed),
			stealthPoint,
		);

		// 9. Derive 20-byte Ethereum address directly from 64-byte uncompressed pubkey
		const stealthAddress =
			/** @type {import('../Address/AddressType.js').AddressType} */ (
				Keccak256.hash(stealthPubKey).slice(12)
			);

		return {
			stealthAddress,
			ephemeralPublicKey,
			viewTag,
		};
	} catch (error) {
		throw new StealthAddressGenerationError(
			`Stealth address generation failed: ${error}`,
			{
				code: "GENERATION_FAILED",
				cause: error,
			},
		);
	}
}
