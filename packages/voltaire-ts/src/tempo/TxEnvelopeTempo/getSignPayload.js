import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import { getKeychainPayload } from "../SignatureEnvelope/getKeychainPayload.js";
import { encode } from "./encode.js";
import { from } from "./from.js";

/**
 * Get the hash that the sender signs
 *
 * To sign with an access key, pass the account it acts for as `options.from`,
 * and wrap the signature in a keychain envelope.
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoInput} envelope - Transaction. Existing signatures do not change the hash.
 * @param {{ from?: import('../../primitives/Address/AddressType.js').AddressType }} [options] - Account that an access key signs for
 * @returns {import('../../primitives/Hash/HashType.js').HashType} Hash to sign
 * @throws {InvalidTxEnvelopeError} If two fields contradict each other
 * @throws {InvalidFormatError} If an integer is not a bigint
 * @throws {InvalidLengthError} If a field has the wrong size
 * @throws {InvalidRangeError} If an integer is out of range
 * @example
 * ```javascript
 * import { TxEnvelopeTempo } from '@tevm/voltaire/tempo';
 * const payload = TxEnvelopeTempo.getSignPayload(envelope);
 * const accessKeyPayload = TxEnvelopeTempo.getSignPayload(envelope, { from: account });
 * ```
 */
export function getSignPayload(envelope, options = {}) {
	const { feePayerSignature, signature: _, ...unsigned } = from(envelope);
	const encoded = encode({
		...unsigned,
		// The sender signs before the fee payer does.
		...(feePayerSignature !== undefined && { feePayerSignature: null }),
	});
	const payload =
		/** @type {import('../../primitives/Hash/HashType.js').HashType} */ (
			/** @type {Uint8Array} */ (keccak256(encoded))
		);
	return options.from ? getKeychainPayload(payload, options.from) : payload;
}
