import {
	COMPONENT_SIZE,
	ECDSA_SIZE,
	ECDSA_WITH_V_SIZE,
	ED25519_SIZE,
} from "./constants.js";
import { InvalidSignatureLengthError } from "./errors.js";
import { fromEd25519 } from "./fromEd25519.js";
import { fromP256 } from "./fromP256.js";
import { fromSecp256k1 } from "./fromSecp256k1.js";

/**
 * Decode 64-byte compact ECDSA (EIP-2098) signature
 *
 * @param {Uint8Array} bytes
 * @param {import('./SignatureType.js').SignatureAlgorithm} algorithm
 * @param {number | undefined} explicitV
 * @returns {import('./SignatureType.js').SignatureType | undefined}
 */
function decodeCompactEcdsa(bytes, algorithm, explicitV) {
	const r = /** @type {import('../Hash/HashType.js').HashType} */ (
		bytes.slice(0, COMPONENT_SIZE)
	);
	const sBytes = bytes.slice(COMPONENT_SIZE, ECDSA_SIZE);

	// EIP-2098: Extract yParity from bit 255 of s
	const sFirst = sBytes[0] ?? 0;
	const yParity = explicitV !== undefined ? explicitV : (sFirst & 0x80) >> 7;

	// Clear bit 255 from s
	const s = /** @type {import('../Hash/HashType.js').HashType} */ (
		new Uint8Array(sBytes)
	);
	s[0] = sFirst & 0x7f;

	if (algorithm === "secp256k1") {
		return fromSecp256k1(r, s, yParity);
	}
	if (algorithm === "p256") {
		return fromP256(r, s);
	}
	return undefined;
}

/**
 * Create Signature from compact format (EIP-2098: supports yParity in bit 255 of s)
 *
 * For 64-byte secp256k1 and p256 input, bit 255 of s is always cleared.
 *
 * @see https://voltaire.tevm.sh/primitives/signature for Signature documentation
 * @param {Uint8Array} bytes - Compact signature bytes (64 or 65 bytes)
 * @param {import('./SignatureType.js').SignatureAlgorithm | number} algorithmOrV - Algorithm or explicit v value
 * @returns {import('./SignatureType.js').SignatureType} Signature
 * @throws {InvalidSignatureLengthError} If bytes is not a Uint8Array, its length is invalid for the algorithm, or the algorithm is unknown
 *
 * @example
 * ```typescript
 * // EIP-2098: Extract yParity from bit 255 of s (64 bytes)
 * const sig1 = Signature.fromCompact(bytes64, 'secp256k1');
 *
 * // Explicit v value (64 bytes)
 * const sig2 = Signature.fromCompact(bytes64, 0);
 *
 * // Legacy: 65 bytes with v at end
 * const sig3 = Signature.fromCompact(bytes65, 'secp256k1');
 *
 * // Ed25519 (64 bytes)
 * const sig4 = Signature.fromCompact(bytes64, 'ed25519');
 * ```
 */
export function fromCompact(bytes, algorithmOrV) {
	if (!(bytes instanceof Uint8Array)) {
		throw new InvalidSignatureLengthError(
			"Signature bytes must be a Uint8Array",
			{
				value: bytes,
				expected: `${ECDSA_SIZE} or ${ECDSA_WITH_V_SIZE} bytes`,
				docsPath: "/primitives/signature/from-compact#error-handling",
			},
		);
	}
	const algorithm =
		typeof algorithmOrV === "string" ? algorithmOrV : "secp256k1";
	const explicitV = typeof algorithmOrV === "number" ? algorithmOrV : undefined;

	if (algorithm === "ed25519") {
		if (bytes.length !== ED25519_SIZE) {
			throw new InvalidSignatureLengthError(
				`Ed25519 signature must be ${ED25519_SIZE} bytes, got ${bytes.length}`,
				{
					value: bytes.length,
					expected: `${ED25519_SIZE} bytes`,
					docsPath: "/primitives/signature/from-compact#error-handling",
				},
			);
		}
		return fromEd25519(bytes);
	}

	if (bytes.length === ECDSA_SIZE) {
		const decoded = decodeCompactEcdsa(bytes, algorithm, explicitV);
		if (decoded) return decoded;
	}

	if (bytes.length === ECDSA_WITH_V_SIZE && algorithm === "secp256k1") {
		const r = /** @type {import('../Hash/HashType.js').HashType} */ (
			bytes.slice(0, COMPONENT_SIZE)
		);
		const s = /** @type {import('../Hash/HashType.js').HashType} */ (
			bytes.slice(COMPONENT_SIZE, ECDSA_SIZE)
		);
		const v = /** @type {number} */ (bytes[64]);
		return fromSecp256k1(r, s, v);
	}

	throw new InvalidSignatureLengthError(
		`Invalid signature length for ${algorithm}: ${bytes.length} bytes`,
		{
			value: bytes.length,
			expected:
				algorithm === "secp256k1"
					? `${ECDSA_SIZE} or ${ECDSA_WITH_V_SIZE} bytes`
					: `${ECDSA_SIZE} bytes`,
			context: { algorithm },
			docsPath: "/primitives/signature/from-compact#error-handling",
		},
	);
}
