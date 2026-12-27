import { secp256k1 } from "@noble/curves/secp256k1.js";
import * as Keccak256 from "../../crypto/Keccak256/index.js";
import * as Secp256k1 from "../../crypto/Secp256k1/index.js";
import * as BrandedAddress from "../Address/internal-index.js";
import { computeStealthPrivateKey } from "./computeStealthPrivateKey.js";
import { computeViewTag } from "./computeViewTag.js";
import { COMPRESSED_PUBLIC_KEY_SIZE, PRIVATE_KEY_SIZE } from "./constants.js";
import { decompressPublicKey } from "./decompressPublicKey.js";
import { StealthAddressError } from "./errors.js";

/**
 * Check if stealth address belongs to recipient
 *
 * Implements ERC-5564 stealth address checking:
 * 1. Compute shared secret: ECDH(viewingPrivKey, ephemeralPubKey)
 * 2. Hash shared secret
 * 3. Check view tag matches (fast rejection)
 * 4. If matches, compute stealth private key
 * 5. Derive address and verify match
 *
 * @see https://eips.ethereum.org/EIPS/eip-5564#stealth-address-checking
 * @see https://voltaire.tevm.sh/primitives/stealth-address for StealthAddress documentation
 * @since 0.0.0
 * @param {Uint8Array} viewingPrivateKey - 32-byte viewing private key
 * @param {import('./StealthAddressType.js').EphemeralPublicKey} ephemeralPublicKey - 33-byte compressed ephemeral public key
 * @param {import('./StealthAddressType.js').ViewTag} viewTag - View tag from announcement
 * @param {import('./StealthAddressType.js').SpendingPublicKey} spendingPublicKey - 33-byte compressed spending public key
 * @param {import('../Address/AddressType.js').AddressType} stealthAddress - Announced stealth address
 * @param {Uint8Array} [spendingPrivateKey] - Optional 32-byte spending private key to derive the spendable stealth private key directly
 * @returns {import('./StealthAddressType.js').CheckStealthAddressResult} Match result with optional stealth private key and hashedSecret
 * @example
 * ```javascript
 * import * as StealthAddress from './primitives/StealthAddress/index.js';
 *
 * // Recipient scans announcements
 * const result = StealthAddress.checkStealthAddress(
 *   viewingPrivateKey,
 *   announcement.ephemeralPublicKey,
 *   announcement.viewTag,
 *   spendingPublicKey,
 *   announcement.stealthAddress
 * );
 *
 * if (result.isForRecipient) {
 *   console.log('Found stealth payment!');
 *   // Use result.stealthPrivateKey to spend
 * }
 * ```
 */
export function checkStealthAddress(
	viewingPrivateKey,
	ephemeralPublicKey,
	viewTag,
	spendingPublicKey,
	stealthAddress,
	spendingPrivateKey,
) {
	if (viewingPrivateKey.length !== PRIVATE_KEY_SIZE) {
		throw new StealthAddressError(
			`Viewing private key must be ${PRIVATE_KEY_SIZE} bytes, got ${viewingPrivateKey.length}`,
			{
				code: "INVALID_VIEWING_PRIVATE_KEY_LENGTH",
				context: { actualLength: viewingPrivateKey.length },
			},
		);
	}

	if (ephemeralPublicKey.length !== COMPRESSED_PUBLIC_KEY_SIZE) {
		throw new StealthAddressError(
			`Ephemeral public key must be ${COMPRESSED_PUBLIC_KEY_SIZE} bytes, got ${ephemeralPublicKey.length}`,
			{
				code: "INVALID_EPHEMERAL_PUBLIC_KEY_LENGTH",
				context: { actualLength: ephemeralPublicKey.length },
			},
		);
	}

	if (spendingPublicKey.length !== COMPRESSED_PUBLIC_KEY_SIZE) {
		throw new StealthAddressError(
			`Spending public key must be ${COMPRESSED_PUBLIC_KEY_SIZE} bytes, got ${spendingPublicKey.length}`,
			{
				code: "INVALID_SPENDING_PUBLIC_KEY_LENGTH",
				context: { actualLength: spendingPublicKey.length },
			},
		);
	}

	try {
		// 1. Compute shared secret per ERC-5564 Scheme ID 1:
		// 33-byte compressed SEC1 point S = p_view * P_ephemeral
		const sharedSecret = secp256k1.getSharedSecret(
			viewingPrivateKey,
			ephemeralPublicKey,
			true,
		);

		// 2. Hash compressed shared secret: s_h = keccak256(compress(S))
		const hashedSecret = Keccak256.hash(sharedSecret);

		// 3. Check view tag for fast rejection
		const computedViewTag = computeViewTag(hashedSecret);
		if (computedViewTag !== viewTag) {
			// Not for this recipient (255/256 probability)
			return { isForRecipient: false };
		}

		// 4. View tag matches, compute stealth point: hashedSecret * G
		const stealthPoint = Secp256k1.scalarMultiply(hashedSecret);

		// 5. Decompress spending public key
		const spendingPubKeyUncompressed = decompressPublicKey(spendingPublicKey);

		// 6. Compute stealth public key: spendingPubKey + stealthPoint
		const stealthPubKey = Secp256k1.addPoints(
			/** @type {*} */ (spendingPubKeyUncompressed),
			stealthPoint,
		);

		// 7. Derive 20-byte Ethereum address directly from 64-byte uncompressed pubkey
		const computedStealthAddress =
			/** @type {import('../Address/AddressType.js').AddressType} */ (
				Keccak256.hash(stealthPubKey).slice(12)
			);

		// 8. Check if addresses match
		const addressesMatch = BrandedAddress.equals(
			computedStealthAddress,
			stealthAddress,
		);

		if (!addressesMatch) {
			return { isForRecipient: false };
		}

		// When spendingPrivateKey is supplied, derive the spendable stealth private key
		// (spendingPrivateKey + hashedSecret) mod n. Otherwise preserve legacy behavior
		// returning hashedSecret as stealthPrivateKey for computeStealthPrivateKey().
		const stealthPrivateKey = spendingPrivateKey
			? computeStealthPrivateKey(spendingPrivateKey, hashedSecret)
			: hashedSecret;

		return {
			isForRecipient: true,
			stealthPrivateKey,
			hashedSecret,
		};
	} catch (error) {
		throw new StealthAddressError(`Stealth address checking failed: ${error}`, {
			code: "CHECK_FAILED",
			cause: error,
		});
	}
}
