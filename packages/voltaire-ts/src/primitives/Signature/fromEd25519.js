import { ED25519_SIZE } from "./constants.js";
import { InvalidSignatureLengthError } from "./errors.js";

/**
 * Create Signature from Ed25519 signature
 *
 * @see https://voltaire.tevm.sh/primitives/signature for Signature documentation
 * @param {Uint8Array} signature - Ed25519 signature (64 bytes)
 * @returns {import('./SignatureType.js').SignatureType} Signature
 * @throws {InvalidSignatureLengthError} If signature is not 64 bytes
 *
 * @example
 * ```typescript
 * const sig = Signature.fromEd25519(signature);
 * ```
 */
export function fromEd25519(signature) {
	if (!(signature instanceof Uint8Array)) {
		throw new InvalidSignatureLengthError(
			"Ed25519 signature must be a Uint8Array",
			{
				value: signature,
				expected: `${ED25519_SIZE} bytes`,
				docsPath: "/primitives/signature/from-ed25519#error-handling",
			},
		);
	}
	if (signature.length !== ED25519_SIZE) {
		throw new InvalidSignatureLengthError(
			`Ed25519 signature must be ${ED25519_SIZE} bytes, got ${signature.length}`,
			{
				value: signature.length,
				expected: `${ED25519_SIZE} bytes`,
				docsPath: "/primitives/signature/from-ed25519#error-handling",
			},
		);
	}

	const result = new Uint8Array(signature);

	// Add metadata (algorithm)
	Object.assign(result, { algorithm: "ed25519" });

	return /** @type {import('./SignatureType.js').SignatureType} */ (result);
}
