import { from as fromAuthorization } from "../AuthorizationTempo/from.js";
import { from as fromKeyAuthorization } from "../KeyAuthorization/from.js";
import { from as fromSignature } from "../SignatureEnvelope/from.js";
import { assert } from "./assert.js";
import { TYPE } from "./constants.js";
import { deserialize } from "./deserialize.js";
import { InvalidTxEnvelopeError } from "./errors.js";

/** @typedef {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoInput} TxEnvelopeTempoInput */

/**
 * Create a Tempo transaction
 *
 * Fills in omitted fields and checks the result. Pass the transaction again
 * with `options.signature` to attach a signature.
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @see https://tempo.com/docs/protocol/transactions/spec-tempo-transaction/
 * @since 0.8.0
 * @param {TxEnvelopeTempoInput | Uint8Array} envelope - Transaction fields, or an encoded transaction
 * @param {import('./TxEnvelopeTempoType.js').FromOptions} [options] - Signatures to attach
 * @returns {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoType} Transaction
 * @throws {InvalidTxEnvelopeError} If two fields contradict each other
 * @throws {InvalidFormatError} If an integer is not a bigint or a signature is malformed
 * @throws {InvalidLengthError} If a field has the wrong size
 * @throws {InvalidRangeError} If an integer is out of range
 * @throws {DecodingError} If encoded input is malformed
 * @example
 * ```javascript
 * import { Secp256k1 } from '@tevm/voltaire';
 * import { TxEnvelopeTempo } from '@tevm/voltaire/tempo';
 *
 * const envelope = TxEnvelopeTempo.from({
 *   calls: [{ to: token, data }],
 *   chainId: 4217n,
 *   gasLimit: 100_000n,
 *   maxFeePerGas: 20_000_000_000n,
 * });
 * const payload = TxEnvelopeTempo.getSignPayload(envelope);
 * const signed = TxEnvelopeTempo.from(envelope, {
 *   signature: Secp256k1.signHash(payload, privateKey),
 * });
 * ```
 */
export function from(envelope, options = {}) {
	const input =
		envelope instanceof Uint8Array ? deserialize(envelope) : envelope;
	const feePayerSignature =
		options.feePayerSignature === undefined
			? input.feePayerSignature
			: options.feePayerSignature;
	const result = {
		type: TYPE,
		...withDefaults(input),
		calls: input.calls,
		chainId: input.chainId,
		...(feePayerSignature !== undefined && { feePayerSignature }),
		...(input.feeToken && { feeToken: input.feeToken }),
		...(input.from && { from: input.from }),
		...(input.keyAuthorization && {
			keyAuthorization: toKeyAuthorization(input.keyAuthorization),
		}),
		...toSignature(options.signature ?? input.signature),
		...(input.validAfter !== undefined && { validAfter: input.validAfter }),
		...(input.validBefore !== undefined && { validBefore: input.validBefore }),
	};
	assert(result);
	return result;
}

/** @param {TxEnvelopeTempoInput} input */
function withDefaults(input) {
	return {
		accessList: input.accessList ?? [],
		authorizationList: (input.authorizationList ?? []).map(toAuthorization),
		gasLimit: input.gasLimit ?? 0n,
		maxFeePerGas: input.maxFeePerGas ?? 0n,
		maxPriorityFeePerGas: input.maxPriorityFeePerGas ?? 0n,
		nonce: input.nonce ?? 0n,
		nonceKey: input.nonceKey ?? 0n,
	};
}

/** @param {TxEnvelopeTempoInput["signature"]} value */
function toSignature(value) {
	return value ? { signature: fromSignature(value) } : {};
}

/** @param {NonNullable<TxEnvelopeTempoInput["authorizationList"]>[number]} value */
function toAuthorization(value) {
	const { signature, ...authorization } = fromAuthorization(value);
	if (!signature) throw unsigned("authorizationList");
	return { ...authorization, signature };
}

/** @param {NonNullable<TxEnvelopeTempoInput["keyAuthorization"]>} value */
function toKeyAuthorization(value) {
	const { signature, ...authorization } = fromKeyAuthorization(value);
	if (!signature) throw unsigned("keyAuthorization");
	return { ...authorization, signature };
}

/** @param {string} field */
function unsigned(field) {
	return new InvalidTxEnvelopeError(`${field} needs a signature`);
}
