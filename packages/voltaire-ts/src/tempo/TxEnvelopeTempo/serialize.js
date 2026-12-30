import { encode } from "./encode.js";
import { from } from "./from.js";
import { getSender } from "./getSender.js";

/**
 * Encode a transaction
 *
 * Without a signature, the result is what the sender signs. With
 * `feePayerSignature: null`, it leaves out `feeToken`, because the fee payer
 * chooses the token.
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @see https://tempo.com/docs/protocol/transactions/spec-tempo-transaction/
 * @since 0.8.0
 * @param {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoInput} envelope - Transaction
 * @param {import('./TxEnvelopeTempoType.js').SerializeOptions} [options] - Output format
 * @returns {Uint8Array} Type byte, then the RLP-encoded fields
 * @throws {InvalidTxEnvelopeError} If two fields contradict each other, or the fee payer format has no sender
 * @throws {InvalidFormatError} If an integer is not a bigint or a signature is malformed
 * @throws {InvalidLengthError} If a field has the wrong size
 * @throws {InvalidRangeError} If an integer is out of range
 * @example
 * ```javascript
 * import { TxEnvelopeTempo } from '@tevm/voltaire/tempo';
 * const raw = TxEnvelopeTempo.serialize(signed);
 * ```
 */
export function serialize(envelope, options = {}) {
	const resolved = from(envelope);
	if (options.format !== "feePayer") return encode(resolved);
	return encode(resolved, options.sender ?? getSender(resolved));
}
