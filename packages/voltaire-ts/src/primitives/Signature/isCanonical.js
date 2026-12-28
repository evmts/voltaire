import { COMPONENT_SIZE } from "./constants.js";

/**
 * Check if ECDSA signature has canonical s-value (s <= n/2)
 *
 * For secp256k1 and p256, a signature is canonical if s <= curve_order / 2
 * This prevents signature malleability.
 *
 * @see https://voltaire.tevm.sh/primitives/signature for Signature documentation
 * @param {import('./SignatureType.js').SignatureType} signature - Signature to check
 * @returns {boolean} True if signature is canonical or Ed25519
 * @throws {never}
 *
 * @example
 * ```typescript
 * if (!Signature.isCanonical(sig)) {
 *   sig = Signature.normalize(sig);
 * }
 * ```
 */
export function isCanonical(signature) {
	// Ed25519 signatures are always canonical
	if (signature.algorithm === "ed25519") {
		return true;
	}

	// For ECDSA, check if s <= curve_order / 2
	const s = signature.slice(COMPONENT_SIZE, COMPONENT_SIZE * 2);

	// secp256k1 curve order / 2
	const SECP256K1_N_DIV_2 = new Uint8Array([
		0x7f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
		0xff, 0xff, 0xff, 0xff, 0x5d, 0x57, 0x6e, 0x73, 0x57, 0xa4, 0x50, 0x1d,
		0xdf, 0xe9, 0x2f, 0x46, 0x68, 0x1b, 0x20, 0xa0,
	]);

	// P-256 curve order / 2 (floor(n / 2); verify/smt ts_signature_is_canonical_equiv)
	const P256_N_DIV_2 = new Uint8Array([
		0x7f, 0xff, 0xff, 0xff, 0x80, 0x00, 0x00, 0x00, 0x7f, 0xff, 0xff, 0xff,
		0xff, 0xff, 0xff, 0xff, 0xde, 0x73, 0x7d, 0x56, 0xd3, 0x8b, 0xcf, 0x42,
		0x79, 0xdc, 0xe5, 0x61, 0x7e, 0x31, 0x92, 0xa8,
	]);

	const threshold =
		signature.algorithm === "secp256k1" ? SECP256K1_N_DIV_2 : P256_N_DIV_2;

	// Compare s with threshold
	for (let i = 0; i < COMPONENT_SIZE; i++) {
		const sByte = s[i] ?? 0;
		const thresholdByte = threshold[i] ?? 0;
		if (sByte < thresholdByte) return true;
		if (sByte > thresholdByte) return false;
	}

	return true; // Equal to threshold is also canonical
}
