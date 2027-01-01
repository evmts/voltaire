import { MAX_PER_TRANSACTION } from "../../Blob/constants.js";
import { InvalidBlobCountError } from "../../Blob/errors.js";

/**
 * Assert a blob transaction carries 1 to 6 blobs.
 *
 * EIP-7594 caps a transaction at 6 blobs even when the blob schedule allows
 * more blobs per block.
 *
 * @see https://eips.ethereum.org/EIPS/eip-7594
 * @param {number} count
 * @returns {void}
 * @throws {InvalidBlobCountError} If the count is 0 or more than 6
 * @example
 * ```javascript
 * import { assertBlobCount } from './primitives/Transaction/EIP4844/assertBlobCount.js';
 * assertBlobCount(tx.blobVersionedHashes.length);
 * ```
 */
export function assertBlobCount(count) {
	if (count >= 1 && count <= MAX_PER_TRANSACTION) return;
	throw new InvalidBlobCountError(`Invalid blob count: ${count}`, {
		value: count,
		expected: `1-${MAX_PER_TRANSACTION} blobs`,
		docsPath: "/primitives/transaction/eip4844#osaka-network-wrapper",
	});
}
