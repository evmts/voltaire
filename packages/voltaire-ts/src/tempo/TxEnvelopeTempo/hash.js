import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import { InvalidTxEnvelopeError } from "./errors.js";
import { getSignPayload } from "./getSignPayload.js";
import { serialize } from "./serialize.js";

/**
 * Get the hash that identifies a transaction
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoInput} envelope - Signed transaction
 * @param {{ presign?: boolean }} [options] - Set `presign` to get the hash that the sender signs instead
 * @returns {import('../../primitives/Hash/HashType.js').HashType} Keccak-256 hash of the encoded transaction
 * @throws {InvalidTxEnvelopeError} If the transaction lacks a signature it needs, or two fields contradict each other
 * @throws {InvalidFormatError} If an integer is not a bigint or a signature is malformed
 * @throws {InvalidLengthError} If a field has the wrong size
 * @throws {InvalidRangeError} If an integer is out of range
 * @example
 * ```javascript
 * import { TxEnvelopeTempo } from '@tevm/voltaire/tempo';
 * const transactionHash = TxEnvelopeTempo.hash(signed);
 * ```
 */
export function hash(envelope, options = {}) {
	if (options.presign) return getSignPayload(envelope);
	if (!envelope.signature) {
		throw new InvalidTxEnvelopeError("The sender has not signed");
	}
	if (envelope.feePayerSignature === null) {
		throw new InvalidTxEnvelopeError("The fee payer has not signed");
	}
	return /** @type {import('../../primitives/Hash/HashType.js').HashType} */ (
		/** @type {Uint8Array} */ (keccak256(serialize(envelope)))
	);
}
