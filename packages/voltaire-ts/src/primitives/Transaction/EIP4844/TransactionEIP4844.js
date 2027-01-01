export * from "./BlobSidecarType.js";
export * from "./TransactionEIP4844Type.js";

// Import crypto dependencies
import { hash as keccak256 } from "../../../crypto/Keccak256/hash.js";
import {
	recoverPublicKey as secp256k1RecoverPublicKey,
	verify as secp256k1Verify,
} from "../../../crypto/Secp256k1/index.js";
import { InvalidRangeError } from "../../errors/index.js";
import { encode as rlpEncode } from "../../Rlp/encode.js";
import { Type } from "../types.js";
import { assertBlobCount } from "./assertBlobCount.js";
import {
	assertBlobSidecar,
	OSAKA_WRAPPER_VERSION,
} from "./assertBlobSidecar.js";
import { CreateBlobSidecar } from "./createBlobSidecar.js";
import { deserialize } from "./deserialize.js";
import { deserializeNetworkWrapper } from "./deserializeNetworkWrapper.js";
import { getBlobGasCost } from "./getBlobGasCost.js";
import { getEffectiveGasPrice } from "./getEffectiveGasPrice.js";
import { getSender } from "./getSender.js";
import { getSidecarVersionedHashes } from "./getSidecarVersionedHashes.js";
import { GetSigningHash } from "./getSigningHash.js";
import { Hash } from "./hash.js";
import { serialize } from "./serialize.js";
import { serializeNetworkWrapper } from "./serializeNetworkWrapper.js";
import { ValidateNetworkWrapper } from "./validateNetworkWrapper.js";
import { VerifySignature } from "./verifySignature.js";

// Create instantiated methods with crypto
const getSigningHash = GetSigningHash({ keccak256, rlpEncode });
const hash = Hash({ keccak256 });
const verifySignature = VerifySignature({
	keccak256,
	rlpEncode,
	secp256k1RecoverPublicKey,
	secp256k1Verify,
});

// Re-export factories for tree-shaking
// Export individual functions (instantiated with crypto)
export {
	assertBlobCount,
	assertBlobSidecar,
	CreateBlobSidecar,
	deserialize,
	deserializeNetworkWrapper,
	GetSigningHash,
	getBlobGasCost,
	getEffectiveGasPrice,
	getSender,
	getSidecarVersionedHashes,
	getSigningHash,
	Hash,
	hash,
	OSAKA_WRAPPER_VERSION,
	serialize,
	serializeNetworkWrapper,
	ValidateNetworkWrapper,
	VerifySignature,
	verifySignature,
};

/**
 * @typedef {import('./TransactionEIP4844Type.js').TransactionEIP4844Type} TransactionEIP4844Type
 * @typedef {import('./TransactionEIP4844Constructor.js').TransactionEIP4844Constructor} TransactionEIP4844Constructor
 */

/**
 * Factory function for creating EIP-4844 Transaction instances
 *
 * @type {TransactionEIP4844Constructor}
 */
export function TransactionEIP4844(
	/** @type {Parameters<TransactionEIP4844Constructor>[0]} */ tx,
) {
	// Validate maxPriorityFeePerGas <= maxFeePerGas
	if (tx.maxPriorityFeePerGas > tx.maxFeePerGas) {
		throw new InvalidRangeError(
			"Max priority fee per gas cannot exceed max fee per gas",
			{
				code: "MAX_PRIORITY_FEE_TOO_HIGH",
				value: tx.maxPriorityFeePerGas,
				expected: `Max priority fee <= ${tx.maxFeePerGas}`,
				context: {
					maxPriorityFeePerGas: tx.maxPriorityFeePerGas,
					maxFeePerGas: tx.maxFeePerGas,
				},
				docsPath: "/primitives/transaction/validate-gas-price#error-handling",
			},
		);
	}
	return /** @type {TransactionEIP4844Type} */ ({
		type: Type.EIP4844,
		chainId: tx.chainId,
		nonce: tx.nonce,
		maxPriorityFeePerGas: tx.maxPriorityFeePerGas,
		maxFeePerGas: tx.maxFeePerGas,
		gasLimit: tx.gasLimit,
		to: tx.to,
		value: tx.value,
		data: tx.data,
		accessList: tx.accessList,
		maxFeePerBlobGas: tx.maxFeePerBlobGas,
		blobVersionedHashes: tx.blobVersionedHashes,
		yParity: tx.yParity,
		r: tx.r,
		s: tx.s,
	});
}

TransactionEIP4844.deserialize = (/** @type {Uint8Array} */ bytes) =>
	TransactionEIP4844(deserialize(bytes));
TransactionEIP4844.deserialize.prototype = TransactionEIP4844.prototype;

TransactionEIP4844.serialize = serialize;
TransactionEIP4844.hash = hash;
TransactionEIP4844.getSigningHash = getSigningHash;
TransactionEIP4844.getSender = getSender;
TransactionEIP4844.verifySignature = verifySignature;
TransactionEIP4844.getEffectiveGasPrice = getEffectiveGasPrice;
TransactionEIP4844.getBlobGasCost = getBlobGasCost;

TransactionEIP4844.prototype.serialize =
	Function.prototype.call.bind(serialize);
TransactionEIP4844.prototype.hash = Function.prototype.call.bind(hash);
TransactionEIP4844.prototype.getSigningHash =
	Function.prototype.call.bind(getSigningHash);
TransactionEIP4844.prototype.getSender =
	Function.prototype.call.bind(getSender);
TransactionEIP4844.prototype.verifySignature =
	Function.prototype.call.bind(verifySignature);
TransactionEIP4844.prototype.getEffectiveGasPrice =
	Function.prototype.call.bind(getEffectiveGasPrice);
TransactionEIP4844.prototype.getBlobGasCost =
	Function.prototype.call.bind(getBlobGasCost);
