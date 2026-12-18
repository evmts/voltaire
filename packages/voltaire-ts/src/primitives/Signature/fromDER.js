import { COMPONENT_SIZE } from "./constants.js";
import { InvalidDERError } from "./errors.js";
import { fromP256 } from "./fromP256.js";
import { fromSecp256k1 } from "./fromSecp256k1.js";

/**
 * Create Signature from DER-encoded ECDSA signature
 *
 * @param {Uint8Array} der - DER-encoded signature
 * @param {import('./SignatureType.js').SignatureAlgorithm} algorithm - Algorithm (secp256k1 or p256)
 * @param {number} [v] - Optional recovery ID for secp256k1
 * @returns {import('./SignatureType.js').SignatureType} Signature
 * @throws {InvalidDERError} If DER encoding is invalid
 *
 * @example
 * ```typescript
 * const sig = Signature.fromDER(derBytes, 'secp256k1', 27);
 * ```
 */
export function fromDER(der, algorithm, v) {
	if (!(der instanceof Uint8Array)) {
		throw new InvalidDERError("DER signature must be a Uint8Array", {
			value: der,
			expected: "Uint8Array",
			docsPath: "/primitives/signature/from-der#error-handling",
		});
	}
	if (algorithm !== "secp256k1" && algorithm !== "p256") {
		throw new InvalidDERError(
			`DER decoding only supported for ECDSA signatures, got ${algorithm}`,
			{
				value: algorithm,
				expected: "secp256k1 or p256",
				docsPath: "/primitives/signature/from-der#error-handling",
			},
		);
	}

	// Parse DER SEQUENCE
	let pos = 0;

	// Check SEQUENCE tag
	const seqTag = der[pos++];
	if (seqTag !== 0x30) {
		throw new InvalidDERError("Expected SEQUENCE tag (0x30)", {
			value: `0x${seqTag?.toString(16)}`,
			expected: "0x30",
			docsPath: "/primitives/signature/from-der#error-handling",
		});
	}

	// Get SEQUENCE length (strict short-form DER length < 0x80)
	const seqLength = der[pos++];
	if (
		seqLength === undefined ||
		seqLength >= 0x80 ||
		pos + seqLength !== der.length
	) {
		throw new InvalidDERError("Invalid SEQUENCE length", {
			value: seqLength,
			expected: `${der.length - pos} bytes`,
			docsPath: "/primitives/signature/from-der#error-handling",
		});
	}

	// Parse r with BIP-66 strict canonical DER integer rules
	const rTag = der[pos++];
	if (rTag !== 0x02) {
		throw new InvalidDERError("Expected INTEGER tag (0x02) for r", {
			value: `0x${rTag?.toString(16)}`,
			expected: "0x02",
			docsPath: "/primitives/signature/from-der#error-handling",
		});
	}
	const rLength = der[pos++];
	if (
		rLength === undefined ||
		rLength === 0 ||
		rLength >= 0x80 ||
		pos + rLength > der.length
	) {
		throw new InvalidDERError("Invalid r length", {
			value: rLength,
			docsPath: "/primitives/signature/from-der#error-handling",
		});
	}
	const rBytes = der.subarray(pos, pos + rLength);
	pos += rLength;
	if (
		/** @type {number} */ ((rBytes[0]) & 0x80) !== 0 ||
		(rLength > 1 &&
			rBytes[0] === 0x00 &&
			/** @type {number} */ ((rBytes[1]) & 0x80) === 0)
	) {
		throw new InvalidDERError("Non-canonical DER integer for r", {
			value: rBytes,
			docsPath: "/primitives/signature/from-der#error-handling",
		});
	}

	// Parse s with BIP-66 strict canonical DER integer rules
	const sTag = der[pos++];
	if (sTag !== 0x02) {
		throw new InvalidDERError("Expected INTEGER tag (0x02) for s", {
			value: `0x${sTag?.toString(16)}`,
			expected: "0x02",
			docsPath: "/primitives/signature/from-der#error-handling",
		});
	}
	const sLength = der[pos++];
	if (
		sLength === undefined ||
		sLength === 0 ||
		sLength >= 0x80 ||
		pos + sLength > der.length
	) {
		throw new InvalidDERError("Invalid s length", {
			value: sLength,
			docsPath: "/primitives/signature/from-der#error-handling",
		});
	}
	const sBytes = der.subarray(pos, pos + sLength);
	pos += sLength;
	if (
		/** @type {number} */ ((sBytes[0]) & 0x80) !== 0 ||
		(sLength > 1 &&
			sBytes[0] === 0x00 &&
			/** @type {number} */ ((sBytes[1]) & 0x80) === 0)
	) {
		throw new InvalidDERError("Non-canonical DER integer for s", {
			value: sBytes,
			docsPath: "/primitives/signature/from-der#error-handling",
		});
	}

	if (pos !== der.length) {
		throw new InvalidDERError("Unexpected data after signature", {
			value: `${der.length - pos} extra bytes`,
			expected: "no trailing data",
			docsPath: "/primitives/signature/from-der#error-handling",
		});
	}

	// Pad r and s to 32 bytes
	const r = new Uint8Array(COMPONENT_SIZE);
	const s = new Uint8Array(COMPONENT_SIZE);

	// Skip leading 0x00 if present (DER padding for positive integers with high bit set)
	const rStart = rBytes.length > 1 && rBytes[0] === 0x00 ? 1 : 0;
	const sStart = sBytes.length > 1 && sBytes[0] === 0x00 ? 1 : 0;

	const rTrimmed = rBytes.subarray(rStart);
	const sTrimmed = sBytes.subarray(sStart);
	if (rTrimmed.length > COMPONENT_SIZE || sTrimmed.length > COMPONENT_SIZE) {
		throw new InvalidDERError("DER integer component exceeds 32 bytes", {
			value: { rLength: rTrimmed.length, sLength: sTrimmed.length },
			expected: `<= ${COMPONENT_SIZE} bytes`,
			docsPath: "/primitives/signature/from-der#error-handling",
		});
	}

	r.set(rTrimmed, COMPONENT_SIZE - rTrimmed.length);
	s.set(sTrimmed, COMPONENT_SIZE - sTrimmed.length);

	if (algorithm === "secp256k1") {
		return fromSecp256k1(r, s, v);
	}
	return fromP256(r, s);
}
