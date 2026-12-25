import {
	BYTES_PER_BLOB,
	BYTES_PER_COMMITMENT,
	BYTES_PER_PROOF,
	CELLS_PER_EXT_BLOB,
} from "../../../crypto/KZG/constants.js";
import { BlobArrayLengthMismatchError } from "../../Blob/errors.js";
import { InvalidFormatError, InvalidLengthError } from "../../errors/index.js";
import { assertBlobCount } from "./assertBlobCount.js";
import { getSidecarVersionedHashes } from "./getSidecarVersionedHashes.js";

const DOCS = "/primitives/transaction/eip4844#osaka-network-wrapper";

/** EIP-7594 `wrapper_version` */
export const OSAKA_WRAPPER_VERSION = 1;

/**
 * @param {readonly Uint8Array[]} items
 * @param {number} size
 * @param {string} name
 */
function assertItems(items, size, name) {
	for (let i = 0; i < items.length; i++) {
		const item = items[i];
		const length = item instanceof Uint8Array ? item.length : undefined;
		if (length === size) continue;
		throw new InvalidLengthError(
			`${name} at index ${i} must be ${size} bytes, got ${length ?? "not Uint8Array"}`,
			{
				code: -32602,
				value: length,
				expected: `${size} bytes`,
				context: { index: i },
				docsPath: DOCS,
			},
		);
	}
}

/**
 * @param {string} name
 * @param {number} actual
 * @param {number} expected
 */
function assertCount(name, actual, expected) {
	if (actual === expected) return;
	throw new BlobArrayLengthMismatchError(
		`Expected ${expected} ${name}, got ${actual}`,
		{ value: actual, expected: `${expected} ${name}`, docsPath: DOCS },
	);
}

/**
 * Assert an Osaka sidecar is well formed and belongs to a transaction.
 *
 * Checks the wrapper version, the 1 to 6 blob count, every array length and
 * item size, and that each versioned hash commits to its commitment. Does not
 * check KZG proofs: use `ValidateNetworkWrapper` for that.
 *
 * @see https://eips.ethereum.org/EIPS/eip-7594
 * @param {import('./BlobSidecarType.js').BlobSidecarType} sidecar
 * @param {readonly Uint8Array[]} blobVersionedHashes - Hashes from the transaction
 * @returns {void}
 * @throws {InvalidFormatError} If the wrapper version is not 1 or a versioned hash does not match
 * @throws {import('../../Blob/errors.js').InvalidBlobCountError} If there are 0 or more than 6 blobs
 * @throws {BlobArrayLengthMismatchError} If array lengths disagree
 * @throws {InvalidLengthError} If a blob, commitment, or proof has the wrong size
 * @example
 * ```javascript
 * import { assertBlobSidecar } from './primitives/Transaction/EIP4844/assertBlobSidecar.js';
 * assertBlobSidecar(sidecar, tx.blobVersionedHashes);
 * ```
 */
export function assertBlobSidecar(sidecar, blobVersionedHashes) {
	const { wrapperVersion, blobs, commitments, cellProofs } = sidecar;
	if (wrapperVersion !== OSAKA_WRAPPER_VERSION) {
		throw new InvalidFormatError(
			`Unsupported blob wrapper version: ${String(wrapperVersion)}`,
			{
				code: -32602,
				value: wrapperVersion,
				expected: `wrapper version ${OSAKA_WRAPPER_VERSION}`,
				docsPath: DOCS,
			},
		);
	}
	const count = blobs.length;
	assertBlobCount(count);
	assertCount("commitments", commitments.length, count);
	assertCount("cell proofs", cellProofs.length, count * CELLS_PER_EXT_BLOB);
	assertCount("blob versioned hashes", blobVersionedHashes.length, count);
	assertItems(blobs, BYTES_PER_BLOB, "Blob");
	assertItems(commitments, BYTES_PER_COMMITMENT, "Commitment");
	assertItems(cellProofs, BYTES_PER_PROOF, "Cell proof");

	const expected = getSidecarVersionedHashes(sidecar);
	for (let i = 0; i < count; i++) {
		const actual = blobVersionedHashes[i];
		if (
			actual?.length === 32 &&
			expected[i]?.every((byte, j) => byte === actual[j])
		) {
			continue;
		}
		throw new InvalidFormatError(
			`Blob versioned hash at index ${i} does not match its commitment`,
			{
				code: -32602,
				value: actual,
				expected: "0x01 || sha256(commitment)[1:]",
				context: { index: i },
				docsPath: DOCS,
			},
		);
	}
}
