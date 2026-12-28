import { MAX_RLP_BLOCK_SIZE } from "./constants.js";

/**
 * Check whether an RLP-encoded execution block exceeds the EIP-7934 byte limit.
 *
 * @see https://voltaire.tevm.sh/primitives/rlp/block-size-limit for block size limit documentation
 * @param {Uint8Array} encodedRlp - The RLP-encoded execution block.
 * @returns {boolean} Whether the encoded size exceeds 8 MiB.
 * @throws {never}
 * @example
 * ```javascript
 * import * as Rlp from './primitives/Rlp/index.js';
 * Rlp.exceedsMaxRlpBlockSize(new Uint8Array(Rlp.MAX_RLP_BLOCK_SIZE)); // => false
 * Rlp.exceedsMaxRlpBlockSize(new Uint8Array(Rlp.MAX_RLP_BLOCK_SIZE + 1)); // => true
 * ```
 */
export function exceedsMaxRlpBlockSize(encodedRlp) {
	return encodedRlp.length > MAX_RLP_BLOCK_SIZE;
}
