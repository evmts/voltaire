import { extractAddress } from "../SignatureEnvelope/extractAddress.js";
import { InvalidTxEnvelopeError } from "./errors.js";
import { getSignPayload } from "./getSignPayload.js";

/**
 * Get the account that sends a transaction
 *
 * Reads it from the signature: a secp256k1 signature recovers to the sender,
 * P256 and WebAuthn signatures carry its public key, and an access key signature
 * names it. Only secp256k1 recovery proves that the sender signed.
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoType} envelope - Transaction with a signature or `from`
 * @returns {import('../../primitives/Address/AddressType.js').AddressType} Sender
 * @throws {InvalidTxEnvelopeError} If the transaction has neither
 * @throws {InvalidSignatureError} If secp256k1 recovery fails
 * @example
 * ```javascript
 * import { TxEnvelopeTempo } from '@tevm/voltaire/tempo';
 * const sender = TxEnvelopeTempo.getSender(signed);
 * ```
 */
export function getSender(envelope) {
	const { from, signature } = envelope;
	if (signature) {
		return extractAddress({
			payload: getSignPayload(envelope),
			root: true,
			signature,
		});
	}
	if (from) return from;
	throw new InvalidTxEnvelopeError("The sender of this transaction is unknown");
}
