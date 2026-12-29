import { from } from "./from.js";

/**
 * Check whether a transaction is well formed
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoInput} envelope - Transaction fields
 * @returns {boolean} False where `TxEnvelopeTempo.from` throws
 * @example
 * ```javascript
 * import { TxEnvelopeTempo } from '@tevm/voltaire/tempo';
 * TxEnvelopeTempo.validate({ calls: [], chainId: 4217n }); // false
 * ```
 */
export function validate(envelope) {
	try {
		from(envelope);
		return true;
	} catch {
		return false;
	}
}
