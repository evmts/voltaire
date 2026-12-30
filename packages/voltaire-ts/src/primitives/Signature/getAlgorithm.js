/**
 * Get the algorithm of a signature
 *
 * @see https://voltaire.tevm.sh/primitives/signature for Signature documentation
 * @param {import('./SignatureType.js').SignatureType} signature - Signature to check
 * @returns {import('./SignatureType.js').SignatureAlgorithm} Signature algorithm
 * @throws {never}
 *
 * @example
 * ```typescript
 * const algorithm = Signature.getAlgorithm(sig);
 * // "secp256k1" | "p256" | "ed25519"
 * ```
 */
export function getAlgorithm(signature) {
	return signature.algorithm;
}
