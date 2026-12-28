import { HEX_BYTE_TABLE } from "../Hex/hexLookup.js";

/**
 * Convert Signature to hex string
 *
 * Formats:
 * - ECDSA without v: 128 hex chars (64 bytes: r + s)
 * - ECDSA with v: 130 hex chars (65 bytes: r + s + v), or more if v is above 255
 * - Ed25519: 128 hex chars (64 bytes)
 *
 * @see https://voltaire.tevm.sh/primitives/signature for Signature documentation
 * @param {import('./SignatureType.js').SignatureType} signature - Signature to convert
 * @param {boolean} [includeV=true] - Include v byte for secp256k1 (if present)
 * @returns {import('../Hex/HexType.js').HexType} Hex string with 0x prefix
 * @throws {never}
 *
 * @example
 * ```typescript
 * const hex = Signature.toHex(sig);
 * // Returns "0x..." (130 chars with v, 128 chars without)
 *
 * // Exclude v even if present
 * const hexNoV = Signature.toHex(sig, false);
 * // Returns "0x..." (128 chars)
 * ```
 */
export function toHex(signature, includeV = true) {
	let result = "0x";

	// Always include r + s (64 bytes)
	for (let i = 0; i < 64; i++) {
		const b = signature[i] ?? 0;
		result += HEX_BYTE_TABLE[b];
	}

	// Include v for secp256k1 if present and requested
	if (
		includeV &&
		signature.algorithm === "secp256k1" &&
		signature.v !== undefined
	) {
		const vHex = signature.v.toString(16);
		// Ensure even length (pad to next even number of chars)
		const paddedVHex = vHex.length % 2 === 0 ? vHex : `0${vHex}`;
		result += paddedVHex;
	}

	return /** @type {import('../Hex/HexType.js').HexType} */ (result);
}
