import { decode } from "../../Rlp/decode.js";
import { encode } from "../../Rlp/encode.js";
import { Type } from "../types.js";
import { assertBlobSidecar } from "./assertBlobSidecar.js";
import { serialize } from "./serialize.js";

/**
 * Serialize a signed blob transaction with its sidecar for
 * `eth_sendRawTransaction` on Osaka and later.
 *
 * Encodes `0x03 || rlp([tx_payload_body, 1, blobs, commitments, cell_proofs])`
 * (EIP-7594). The transaction hash covers only `serialize(tx)`, not the wrapper.
 *
 * @see https://eips.ethereum.org/EIPS/eip-7594
 * @param {import('./TransactionEIP4844Type.js').TransactionEIP4844Type} tx - Signed transaction
 * @param {import('./BlobSidecarType.js').BlobSidecarType} sidecar
 * @returns {Uint8Array} Encoded network wrapper with type prefix
 * @throws {import('../../errors/index.js').ValidationError} If the sidecar is malformed or does not match the transaction
 * @example
 * ```javascript
 * import { serializeNetworkWrapper } from './primitives/Transaction/EIP4844/serializeNetworkWrapper.js';
 * const raw = serializeNetworkWrapper(signedTx, sidecar);
 * ```
 */
export function serializeNetworkWrapper(tx, sidecar) {
	assertBlobSidecar(sidecar, tx.blobVersionedHashes);
	const payloadBody = decode(serialize(tx).subarray(1)).data;
	const encoded = encode([
		payloadBody,
		new Uint8Array([sidecar.wrapperVersion]),
		[...sidecar.blobs],
		[...sidecar.commitments],
		[...sidecar.cellProofs],
	]);
	const result = new Uint8Array(1 + encoded.length);
	result[0] = Type.EIP4844;
	result.set(encoded, 1);
	return result;
}
