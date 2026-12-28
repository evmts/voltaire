export * from "./TransactionEIP1559Type.js";

// Import crypto dependencies
import { hash as keccak256 } from "../../../crypto/Keccak256/hash.js";
import { recoverPublicKey as secp256k1RecoverPublicKey } from "../../../crypto/Secp256k1/index.js";
import { InvalidRangeError } from "../../errors/index.js";
import { encode as rlpEncode } from "../../Rlp/encode.js";
import { Type } from "../types.js";
import { deserialize } from "./deserialize.js";
import { getEffectiveGasPrice } from "./getEffectiveGasPrice.js";
import { getSender } from "./getSender.js";
import { GetSigningHash } from "./getSigningHash.js";
import { Hash } from "./hash.js";
import { serialize } from "./serialize.js";
import { VerifySignature } from "./verifySignature.js";

// Create instantiated methods with crypto
const getSigningHash = GetSigningHash({ keccak256, rlpEncode });
const hash = Hash({ keccak256 });
const verifySignature = VerifySignature({
	keccak256,
	rlpEncode,
	secp256k1RecoverPublicKey,
});

// Re-export factories for tree-shaking
// Export individual functions (instantiated with crypto)
export {
	deserialize,
	GetSigningHash,
	getEffectiveGasPrice,
	getSender,
	getSigningHash,
	Hash,
	hash,
	serialize,
	VerifySignature,
	verifySignature,
};

/**
 * @typedef {import('./TransactionEIP1559Type.js').BrandedTransactionEIP1559} BrandedTransactionEIP1559
 * @typedef {import('./TransactionEIP1559Constructor.js').TransactionEIP1559Constructor} TransactionEIP1559Constructor
 */

/**
 * @param {Parameters<TransactionEIP1559Constructor>[0]} tx
 */
function createTransactionEIP1559(tx) {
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
	return /** @type {BrandedTransactionEIP1559} */ ({
		type: Type.EIP1559,
		chainId: tx.chainId,
		nonce: tx.nonce,
		maxPriorityFeePerGas: tx.maxPriorityFeePerGas,
		maxFeePerGas: tx.maxFeePerGas,
		gasLimit: tx.gasLimit,
		to: tx.to,
		value: tx.value,
		data: tx.data,
		accessList: tx.accessList,
		yParity: tx.yParity,
		r: tx.r,
		s: tx.s,
	});
}

/**
 * Factory function for creating EIP-1559 Transaction instances
 *
 * TypeScript 7 ignores `@type` on a function declaration, so the published
 * constructor type is asserted on this binding instead.
 *
 * @type {TransactionEIP1559Constructor}
 */
export const TransactionEIP1559 = /** @type {TransactionEIP1559Constructor} */ (
	/** @type {unknown} */ (createTransactionEIP1559)
);

// Attach static methods - all EIP1559 methods take tx as first argument
TransactionEIP1559.deserialize =
	/** @type {TransactionEIP1559Constructor["deserialize"]} */ (
		/** @type {unknown} */ (deserialize)
	);
TransactionEIP1559.serialize = serialize;
TransactionEIP1559.hash = hash;
TransactionEIP1559.getSigningHash = getSigningHash;
TransactionEIP1559.getSender = getSender;
TransactionEIP1559.verifySignature = verifySignature;
TransactionEIP1559.getEffectiveGasPrice = getEffectiveGasPrice;

// Bind prototype methods using Function.prototype.call.bind
TransactionEIP1559.prototype =
	/** @type {TransactionEIP1559Constructor["prototype"]} */ (
		/** @type {unknown} */ ({})
	);
TransactionEIP1559.prototype.serialize =
	Function.prototype.call.bind(serialize);
TransactionEIP1559.prototype.hash = Function.prototype.call.bind(hash);
TransactionEIP1559.prototype.getSigningHash =
	Function.prototype.call.bind(getSigningHash);
TransactionEIP1559.prototype.getSender =
	Function.prototype.call.bind(getSender);
TransactionEIP1559.prototype.verifySignature =
	Function.prototype.call.bind(verifySignature);
TransactionEIP1559.prototype.getEffectiveGasPrice =
	Function.prototype.call.bind(getEffectiveGasPrice);
