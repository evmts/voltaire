import {
	BYTES_PER_FIELD_ELEMENT,
	FIELD_ELEMENTS_PER_BLOB,
	SIZE,
} from "./constants.js";
import { InvalidBlobDataSizeError } from "./errors.js";

/**
 * Create blob from arbitrary data using EIP-4844 field element encoding.
 * Format: Each 32-byte field element has byte[0] = 0x00 (BLS field constraint)
 * The first 4 bytes of data space (field 0, bytes 1-4) store the length prefix.
 * Remaining data bytes fill bytes 5-31 of field 0, then bytes 1-31 of subsequent fields.
 *
 * @see https://voltaire.tevm.sh/primitives/blob for Blob documentation
 * @see https://eips.ethereum.org/EIPS/eip-4844 for EIP-4844 specification
 * @since 0.0.0
 * @param {Uint8Array} data - Data to encode (max 126972 bytes)
 * @returns {import('./BlobType.js').BrandedBlob} Blob containing encoded data
 * @throws {InvalidBlobDataSizeError} If data exceeds maximum size
 * @example
 * ```javascript
 * import * as Blob from './primitives/Blob/index.js';
 * const data = new TextEncoder().encode("Hello, blob!");
 * const blob = Blob.fromData(data);
 * ```
 */
export function fromData(data) {
	// Max data bytes: 31 bytes per field element - 4 bytes for length prefix
	// = 4096 * 31 - 4 = 126972 bytes
	const maxDataSize =
		FIELD_ELEMENTS_PER_BLOB * (BYTES_PER_FIELD_ELEMENT - 1) - 4;

	if (data.length > maxDataSize) {
		throw new InvalidBlobDataSizeError(
			`Data too large: ${data.length} bytes (max ${maxDataSize})`,
			{
				value: data.length,
				expected: `max ${maxDataSize} bytes`,
			},
		);
	}

	const blob = new Uint8Array(SIZE);

	// Write 4-byte big-endian length prefix at positions 1-4 of first field element
	// (position 0 must be 0x00 for BLS field constraint)
	const view = new DataView(blob.buffer, blob.byteOffset, blob.byteLength);
	view.setUint32(1, data.length, false); // big-endian

	// Copy data in 31-byte field chunks (field 0 holds 27 bytes at [5..32],
	// subsequent fields hold 31 bytes at [fieldStart+1..fieldStart+32]).
	const firstChunkLen = Math.min(data.length, BYTES_PER_FIELD_ELEMENT - 5);
	if (firstChunkLen > 0) {
		blob.set(data.subarray(0, firstChunkLen), 5);
	}

	const usablePerField = BYTES_PER_FIELD_ELEMENT - 1;
	let dataOffset = firstChunkLen;
	let fieldStart = BYTES_PER_FIELD_ELEMENT;
	while (dataOffset < data.length) {
		const chunkLen = Math.min(data.length - dataOffset, usablePerField);
		blob.set(data.subarray(dataOffset, dataOffset + chunkLen), fieldStart + 1);
		dataOffset += chunkLen;
		fieldStart += BYTES_PER_FIELD_ELEMENT;
	}

	// Rest is already zero-padded from Uint8Array construction

	return /** @type {import('./BlobType.js').BrandedBlob} */ (blob);
}
