import {
	BLS_MODULUS,
	BYTES_PER_BLOB,
	BYTES_PER_FIELD_ELEMENT,
	FIELD_ELEMENTS_PER_BLOB,
} from "./constants.js";
import { KzgInvalidBlobError } from "./errors.js";

const BLS_MODULUS_TOP_BYTE = 0x73;

/**
 * Validate blob format per EIP-4844: exact 131072 bytes and every 32-byte
 * big-endian field element strictly less than BLS_MODULUS.
 *
 * @see https://voltaire.tevm.sh/crypto for crypto documentation
 * @since 0.0.0
 * @param {Uint8Array} blob - Blob to validate
 * @returns {void}
 * @throws {KzgInvalidBlobError} If blob is invalid
 * @example
 * ```javascript
 * import { validateBlob } from './crypto/KZG/index.js';
 * validateBlob(blob); // throws if invalid
 * ```
 */
export function validateBlob(blob) {
	if (!(blob instanceof Uint8Array)) {
		throw new KzgInvalidBlobError("Blob must be Uint8Array", {
			code: -32602,
			context: { blobType: typeof blob },
			docsPath: "/crypto/kzg/validate-blob#error-handling",
		});
	}
	if (blob.length !== BYTES_PER_BLOB) {
		throw new KzgInvalidBlobError(
			`Blob must be ${BYTES_PER_BLOB} bytes, got ${blob.length}`,
			{
				code: -32602,
				context: { actual: blob.length, expected: BYTES_PER_BLOB },
				docsPath: "/crypto/kzg/validate-blob#error-handling",
			},
		);
	}
	for (let i = 0; i < FIELD_ELEMENTS_PER_BLOB; i++) {
		const offset = i * BYTES_PER_FIELD_ELEMENT;
		const topByte = blob[offset] ?? 0;
		if (topByte < BLS_MODULUS_TOP_BYTE) continue;
		let invalid = topByte > BLS_MODULUS_TOP_BYTE;
		if (!invalid) {
			let value = 0n;
			for (let j = 0; j < BYTES_PER_FIELD_ELEMENT; j++) {
				value = (value << 8n) | BigInt(blob[offset + j] ?? 0);
			}
			invalid = value >= BLS_MODULUS;
		}
		if (invalid) {
			throw new KzgInvalidBlobError(
				`Invalid field element at index ${i}: must be < BLS_MODULUS`,
				{
					code: -32602,
					context: { index: i, offset, topByte },
					docsPath: "/crypto/kzg/validate-blob#error-handling",
				},
			);
		}
	}
}
