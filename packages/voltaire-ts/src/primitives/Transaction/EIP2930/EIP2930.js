export * from "./TransactionEIP2930Type.js";

// Import crypto dependencies
import { hash as keccak256 } from "../../../crypto/Keccak256/hash.js";
import { recoverPublicKey as secp256k1RecoverPublicKey } from "../../../crypto/Secp256k1/index.js";
import { encode as rlpEncode } from "../../Rlp/encode.js";
import { Type } from "../types.js";
import { deserialize } from "./deserialize.js";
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
	getSender,
	getSigningHash,
	Hash,
	hash,
	serialize,
	VerifySignature,
	verifySignature,
};

/**
 * @typedef {import('./TransactionEIP2930Type.js').TransactionEIP2930Type} TransactionEIP2930Type
 * @typedef {import('./TransactionEIP2930Constructor.js').TransactionEIP2930Constructor} TransactionEIP2930Constructor
 */

/**
 * @param {Parameters<TransactionEIP2930Constructor>[0]} tx
 */
function createTransactionEIP2930(tx) {
	return /** @type {TransactionEIP2930Type} */ ({
		type: Type.EIP2930,
		chainId: tx.chainId,
		nonce: tx.nonce,
		gasPrice: tx.gasPrice,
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
 * Factory function for creating EIP-2930 Transaction instances
 *
 * TypeScript 7 ignores `@type` on a function declaration, so the published
 * constructor type is asserted on this binding instead.
 *
 * @type {TransactionEIP2930Constructor}
 */
export const TransactionEIP2930 = /** @type {TransactionEIP2930Constructor} */ (
	/** @type {unknown} */ (createTransactionEIP2930)
);

// Initialize prototype before referencing it
TransactionEIP2930.prototype =
	/** @type {TransactionEIP2930Constructor["prototype"]} */ (
		/** @type {unknown} */ ({})
	);

// Attach static methods
TransactionEIP2930.deserialize =
	/** @type {TransactionEIP2930Constructor["deserialize"]} */ (
		/** @type {unknown} */ (
			(/** @type {Uint8Array} */ bytes) => deserialize(bytes)
		)
	);
TransactionEIP2930.deserialize.prototype = TransactionEIP2930.prototype;

TransactionEIP2930.serialize = serialize;
TransactionEIP2930.hash = hash;
TransactionEIP2930.getSigningHash = getSigningHash;
TransactionEIP2930.getSender = getSender;
TransactionEIP2930.verifySignature = verifySignature;

// Bind prototype methods using Function.prototype.call.bind
TransactionEIP2930.prototype.serialize =
	Function.prototype.call.bind(serialize);
TransactionEIP2930.prototype.hash = Function.prototype.call.bind(hash);
TransactionEIP2930.prototype.getSigningHash =
	Function.prototype.call.bind(getSigningHash);
TransactionEIP2930.prototype.getSender =
	Function.prototype.call.bind(getSender);
TransactionEIP2930.prototype.verifySignature =
	Function.prototype.call.bind(verifySignature);
