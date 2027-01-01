import { DecodingError } from "../../errors/index.js";
import { decode } from "../../Rlp/decode.js";
import { encode } from "../../Rlp/encode.js";
import { Type } from "../types.js";
import { decodeBytesField, decodeListField } from "../utils.js";
import {
	assertBlobSidecar,
	OSAKA_WRAPPER_VERSION,
} from "./assertBlobSidecar.js";
import { deserialize } from "./deserialize.js";

/**
 * @param {string} message
 * @param {Record<string, unknown>} context
 * @returns {DecodingError}
 */
function wrapperError(message, context) {
	return new DecodingError(`Invalid blob network wrapper: ${message}`, {
		code: -32602,
		context,
		docsPath: "/primitives/transaction/eip4844#osaka-network-wrapper",
	});
}

/**
 * Split the wrapper into its 5 RLP fields, naming the encodings a batcher is
 * likely to pass by mistake.
 *
 * @param {Uint8Array} data
 * @returns {import('../../Rlp/RlpType.js').BrandedRlp[]}
 */
function decodeFields(data) {
	if (data[0] !== Type.EIP4844) {
		throw wrapperError("missing or wrong type byte", { typeByte: data[0] });
	}
	const { data: item } = decode(data.subarray(1));
	if (item.type !== "list") {
		throw wrapperError("expected list", { type: item.type });
	}
	const fields = item.value;
	if (fields.length === 5) return fields;
	const context = { expected: 5, actual: fields.length };
	if (fields.length === 4) {
		throw wrapperError(
			"pre-Osaka EIP-4844 wrapper with blob proofs, rebuild the sidecar with cell proofs",
			context,
		);
	}
	if (fields.length === 14) {
		throw wrapperError("transaction has no sidecar", context);
	}
	throw wrapperError(`expected 5 fields, got ${fields.length}`, context);
}

/**
 * Deserialize an Osaka (EIP-7594) blob transaction network wrapper.
 *
 * Checks structure and that the sidecar belongs to the transaction. Does not
 * check KZG proofs: use `ValidateNetworkWrapper` for that.
 *
 * @see https://eips.ethereum.org/EIPS/eip-7594
 * @param {Uint8Array} data - `0x03 || rlp([tx_payload_body, 1, blobs, commitments, cell_proofs])`
 * @returns {import('./BlobSidecarType.js').NetworkWrapperType}
 * @throws {DecodingError} If the encoding is malformed or not an Osaka wrapper
 * @throws {import('../../errors/index.js').ValidationError} If the sidecar does not match the transaction
 * @example
 * ```javascript
 * import { deserializeNetworkWrapper } from './primitives/Transaction/EIP4844/deserializeNetworkWrapper.js';
 * const { transaction, sidecar } = deserializeNetworkWrapper(raw);
 * ```
 */
export function deserializeNetworkWrapper(data) {
	const fields = decodeFields(data);
	const body = encode(decodeListField(fields[0], "tx_payload_body"));
	const version = decodeBytesField(fields[1], "wrapper_version");
	if (version.length !== 1 || version[0] !== OSAKA_WRAPPER_VERSION) {
		throw wrapperError("unsupported wrapper version", {
			expected: OSAKA_WRAPPER_VERSION,
			actual: version,
		});
	}
	/**
	 * @param {number} index
	 * @param {string} name
	 */
	const byteList = (index, name) =>
		decodeListField(fields[index], name).map((item, i) =>
			decodeBytesField(item, `${name}[${i}]`),
		);
	/** @type {import('./BlobSidecarType.js').BlobSidecarType} */
	const sidecar = {
		wrapperVersion: OSAKA_WRAPPER_VERSION,
		blobs: byteList(2, "blobs"),
		commitments: byteList(3, "commitments"),
		cellProofs: byteList(4, "cell_proofs"),
	};
	const envelope = new Uint8Array(1 + body.length);
	envelope[0] = Type.EIP4844;
	envelope.set(body, 1);
	const transaction =
		/** @type {import('./TransactionEIP4844Type.js').TransactionEIP4844Type} */ (
			deserialize(envelope)
		);
	assertBlobSidecar(sidecar, transaction.blobVersionedHashes);
	return { transaction, sidecar };
}
