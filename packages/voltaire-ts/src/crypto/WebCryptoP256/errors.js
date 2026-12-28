import { CryptoError } from "../../primitives/errors/CryptoError.js";

/**
 * Error thrown when a `CryptoKey` cannot be used for the requested operation
 *
 * Web Crypto binds a key to one algorithm: a key made for ECDSA cannot derive a
 * shared secret, and a key made for ECDH cannot sign.
 *
 * @see https://voltaire.tevm.sh/crypto/webcrypto-p256 for WebCryptoP256 documentation
 * @since 0.8.0
 */
export class InvalidPrivateKeyAlgorithmError extends CryptoError {
	/** @override @readonly */
	_tag = "InvalidPrivateKeyAlgorithmError";
	/**
	 * @param {string} message
	 * @param {{code?: number, context?: Record<string, unknown>, docsPath?: string, cause?: Error}} [options]
	 */
	constructor(message, options) {
		super(message, {
			code: options?.code ?? -32003,
			context: options?.context,
			docsPath: options?.docsPath ?? "/crypto/webcrypto-p256#error-handling",
			cause: options?.cause,
		});
		this.name = "InvalidPrivateKeyAlgorithmError";
	}
}
