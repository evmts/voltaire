import { TransactionError } from "../../primitives/errors/index.js";

/**
 * Error thrown when fields are valid alone but not together
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 */
export class InvalidTxEnvelopeError extends TransactionError {
	/** @override @readonly */
	_tag = "InvalidTxEnvelopeError";
	/**
	 * @param {string} message
	 * @param {{code?: number, context?: Record<string, unknown>, docsPath?: string, cause?: Error}} [options]
	 */
	constructor(message, options) {
		super(message, {
			...options,
			code: options?.code ?? -32602,
			docsPath: options?.docsPath ?? "/tempo#error-handling",
		});
		this.name = "InvalidTxEnvelopeError";
	}
}
