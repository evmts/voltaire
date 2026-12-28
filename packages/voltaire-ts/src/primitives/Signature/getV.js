import { InvalidAlgorithmError } from "./errors.js";

/**
 * Get v (recovery ID) from secp256k1 signature
 *
 * @see https://voltaire.tevm.sh/primitives/signature for Signature documentation
 * @param {import('./SignatureType.js').SignatureType} signature - Signature
 * @returns {number | undefined} The stored v (27 or 28, yParity 0 or 1, or an EIP-155 value), or undefined if not set
 * @throws {InvalidAlgorithmError} If signature is not secp256k1
 *
 * @example
 * ```typescript
 * const v = Signature.getV(sig);
 * ```
 */
export function getV(signature) {
	if (signature.algorithm !== "secp256k1") {
		throw new InvalidAlgorithmError(
			`getV only supported for secp256k1 signatures, got ${signature.algorithm}`,
			{
				value: signature.algorithm,
				expected: "secp256k1",
				docsPath: "/primitives/signature/get-v#error-handling",
			},
		);
	}

	return signature.v;
}
