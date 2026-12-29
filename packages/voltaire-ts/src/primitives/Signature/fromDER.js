import { COMPONENT_SIZE } from "./constants.js";
import { InvalidDERError } from "./errors.js";
import { fromP256 } from "./fromP256.js";
import { fromSecp256k1 } from "./fromSecp256k1.js";

const DER_DOCS_PATH = "/primitives/signature/from-der#error-handling";

/**
 * Parse a BIP-66 canonical DER INTEGER component into a 32-byte big-endian buffer
 *
 * @param {Uint8Array} der - DER buffer
 * @param {number} offset - Current byte offset
 * @param {"r" | "s"} label - Component name for error reporting
 * @returns {{ value: Uint8Array; nextOffset: number }}
 */
function parseDerInteger(der, offset, label) {
	let pos = offset;
	const tag = der[pos++];
	if (tag !== 0x02) {
		throw new InvalidDERError(`Expected INTEGER tag (0x02) for ${label}`, {
			value: `0x${tag?.toString(16)}`,
			expected: "0x02",
			docsPath: DER_DOCS_PATH,
		});
	}
	const length = der[pos++];
	if (
		length === undefined ||
		length === 0 ||
		length >= 0x80 ||
		pos + length > der.length
	) {
		throw new InvalidDERError(`Invalid ${label} length`, {
			value: length,
			docsPath: DER_DOCS_PATH,
		});
	}
	const bytes = der.subarray(pos, pos + length);
	const first = bytes[0] ?? 0;
	const second = bytes[1] ?? 0;
	if (
		(first & 0x80) !== 0 ||
		(length > 1 && first === 0x00 && (second & 0x80) === 0)
	) {
		throw new InvalidDERError(`Non-canonical DER integer for ${label}`, {
			value: bytes,
			docsPath: DER_DOCS_PATH,
		});
	}
	const trimmed = bytes.subarray(length > 1 && first === 0x00 ? 1 : 0);
	if (trimmed.length > COMPONENT_SIZE) {
		throw new InvalidDERError("DER integer component exceeds 32 bytes", {
			value: { [label]: trimmed.length },
			expected: `<= ${COMPONENT_SIZE} bytes`,
			docsPath: DER_DOCS_PATH,
		});
	}
	const out = new Uint8Array(COMPONENT_SIZE);
	out.set(trimmed, COMPONENT_SIZE - trimmed.length);
	return { value: out, nextOffset: pos + length };
}

/**
 * Create Signature from DER-encoded ECDSA signature
 *
 * @see https://voltaire.tevm.sh/primitives/signature for Signature documentation
 * @param {Uint8Array} der - DER-encoded signature
 * @param {import('./SignatureType.js').SignatureAlgorithm} algorithm - Algorithm (secp256k1 or p256)
 * @param {number} [v] - Optional recovery ID for secp256k1
 * @returns {import('./SignatureType.js').SignatureType} Signature
 * @throws {InvalidDERError} If DER encoding is invalid, or algorithm is not secp256k1 or p256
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
			docsPath: DER_DOCS_PATH,
		});
	}
	if (algorithm !== "secp256k1" && algorithm !== "p256") {
		throw new InvalidDERError(
			`DER decoding only supported for ECDSA signatures, got ${algorithm}`,
			{
				value: algorithm,
				expected: "secp256k1 or p256",
				docsPath: DER_DOCS_PATH,
			},
		);
	}

	let pos = 0;
	const seqTag = der[pos++];
	if (seqTag !== 0x30) {
		throw new InvalidDERError("Expected SEQUENCE tag (0x30)", {
			value: `0x${seqTag?.toString(16)}`,
			expected: "0x30",
			docsPath: DER_DOCS_PATH,
		});
	}

	const seqLength = der[pos++];
	if (
		seqLength === undefined ||
		seqLength >= 0x80 ||
		pos + seqLength !== der.length
	) {
		throw new InvalidDERError("Invalid SEQUENCE length", {
			value: seqLength,
			expected: `${der.length - pos} bytes`,
			docsPath: DER_DOCS_PATH,
		});
	}

	const rParsed = parseDerInteger(der, pos, "r");
	const sParsed = parseDerInteger(der, rParsed.nextOffset, "s");
	if (sParsed.nextOffset !== der.length) {
		throw new InvalidDERError("Unexpected data after signature", {
			value: `${der.length - sParsed.nextOffset} extra bytes`,
			expected: "no trailing data",
			docsPath: DER_DOCS_PATH,
		});
	}

	return algorithm === "secp256k1"
		? fromSecp256k1(rParsed.value, sParsed.value, v)
		: fromP256(rParsed.value, sParsed.value);
}
