import { assertBytes, assertUint } from "../codec.js";
import { assert as assertSignature } from "../SignatureEnvelope/assert.js";
import { InvalidTxEnvelopeError } from "./errors.js";

/** @typedef {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoType} TxEnvelopeTempoType */

/**
 * Require valid transaction fields
 *
 * Checks the fields and the rules between them. It does not verify signatures,
 * balances, nonces or the current time. It does not look inside
 * `authorizationList` and `keyAuthorization`; `TxEnvelopeTempo.from` does.
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @see https://tempo.com/docs/protocol/transactions/spec-tempo-transaction/
 * @since 0.8.0
 * @param {TxEnvelopeTempoType} envelope - Transaction from `TxEnvelopeTempo.from`
 * @returns {void}
 * @throws {InvalidTxEnvelopeError} If two fields contradict each other
 * @throws {InvalidFormatError} If an integer is not a bigint or a signature is malformed
 * @throws {InvalidLengthError} If a field has the wrong size
 * @throws {InvalidRangeError} If an integer is out of range
 * @example
 * ```javascript
 * import { TxEnvelopeTempo } from '@tevm/voltaire/tempo';
 * TxEnvelopeTempo.assert(envelope);
 * ```
 */
export function assert(envelope) {
	assertIntegers(envelope);
	assertCalls(envelope);
	const { feePayerSignature, feeToken, from, signature } = envelope;
	if (feeToken) assertBytes(feeToken, "feeToken", 20);
	if (from) assertBytes(from, "from", 20);
	for (const { address, storageKeys } of envelope.accessList) {
		assertBytes(address, "access list address", 20);
		for (const key of storageKeys) assertBytes(key, "storage key", 32);
	}
	if (signature) assertSignature(signature);
	if (feePayerSignature) {
		assertSignature({ type: "secp256k1", signature: feePayerSignature });
	}
}

/** @param {TxEnvelopeTempoType} envelope */
function assertIntegers(envelope) {
	const { maxFeePerGas, maxPriorityFeePerGas, validAfter, validBefore } =
		envelope;
	assertUint(envelope.chainId, "chainId", 64, 1n);
	assertUint(envelope.gasLimit, "gasLimit", 64);
	assertUint(maxFeePerGas, "maxFeePerGas", 128);
	assertUint(maxPriorityFeePerGas, "maxPriorityFeePerGas", 128);
	assertUint(envelope.nonce, "nonce", 64);
	assertUint(envelope.nonceKey, "nonceKey", 256);
	// Zero encodes like "not set", which would remove the bound.
	if (validAfter !== undefined) assertUint(validAfter, "validAfter", 64, 1n);
	if (validBefore !== undefined) assertUint(validBefore, "validBefore", 64, 1n);
	if (maxPriorityFeePerGas > maxFeePerGas) {
		throw new InvalidTxEnvelopeError(
			"maxPriorityFeePerGas exceeds maxFeePerGas",
			{ context: { maxFeePerGas, maxPriorityFeePerGas } },
		);
	}
	if (validBefore && validAfter && validBefore <= validAfter) {
		throw new InvalidTxEnvelopeError(
			"validBefore must be later than validAfter",
			{ context: { validAfter, validBefore } },
		);
	}
}

/** @param {TxEnvelopeTempoType} envelope */
function assertCalls({ authorizationList, calls }) {
	if (!calls?.length) {
		throw new InvalidTxEnvelopeError("calls cannot be empty");
	}
	calls.forEach(({ data, to, value }, index) => {
		if (data !== undefined) assertBytes(data, `calls[${index}].data`);
		if (value !== undefined) assertUint(value, `calls[${index}].value`, 256);
		if (to) {
			assertBytes(to, `calls[${index}].to`, 20);
		} else if (index > 0) {
			throw new InvalidTxEnvelopeError(
				"Only the first call can create a contract",
				{ context: { index } },
			);
		} else if (authorizationList.length > 0) {
			throw new InvalidTxEnvelopeError(
				"A transaction with an authorizationList cannot create a contract",
			);
		}
	});
}
