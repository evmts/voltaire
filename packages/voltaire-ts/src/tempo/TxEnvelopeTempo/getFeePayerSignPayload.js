import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import { encode } from "./encode.js";
import { from } from "./from.js";
import { getSender } from "./getSender.js";

/**
 * Get the hash that the fee payer signs
 *
 * The fee payer commits to the sender and to `feeToken`.
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoInput} envelope - Transaction. Existing signatures do not change the hash.
 * @param {{ sender?: import('../../primitives/Address/AddressType.js').AddressType }} [options] - Sender. Defaults to the signer of the envelope.
 * @returns {import('../../primitives/Hash/HashType.js').HashType} Hash to sign with secp256k1
 * @throws {InvalidTxEnvelopeError} If the sender is unknown, or two fields contradict each other
 * @throws {InvalidFormatError} If an integer is not a bigint
 * @throws {InvalidLengthError} If a field has the wrong size
 * @throws {InvalidRangeError} If an integer is out of range
 * @example
 * ```javascript
 * import { Secp256k1 } from '@tevm/voltaire';
 * import { TxEnvelopeTempo } from '@tevm/voltaire/tempo';
 *
 * const sponsored = { ...signed, feeToken };
 * const payload = TxEnvelopeTempo.getFeePayerSignPayload(sponsored);
 * const final = TxEnvelopeTempo.from(sponsored, {
 *   feePayerSignature: Secp256k1.signHash(payload, feePayerKey),
 * });
 * ```
 */
export function getFeePayerSignPayload(envelope, options = {}) {
	const resolved = from(envelope);
	const sender = options.sender ?? getSender(resolved);
	const { signature: _, ...unsigned } = resolved;
	return /** @type {import('../../primitives/Hash/HashType.js').HashType} */ (
		/** @type {Uint8Array} */ (keccak256(encode(unsigned, sender)))
	);
}
