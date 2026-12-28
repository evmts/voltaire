import { CryptoError } from "../../primitives/errors/CryptoError.js";

/**
 * Error thrown when the authenticator does not create a usable credential
 *
 * `cause` holds the platform error, such as the `NotAllowedError` a browser
 * raises when the user dismisses the prompt.
 *
 * @see https://voltaire.tevm.sh/crypto/webauthn-p256 for WebAuthnP256 documentation
 * @since 0.8.0
 */
export class CreateCredentialError extends CryptoError {
	/** @override @readonly */
	_tag = "CreateCredentialError";
	/**
	 * @param {string} message
	 * @param {{code?: number, context?: Record<string, unknown>, docsPath?: string, cause?: Error}} [options]
	 */
	constructor(message, options) {
		super(message, {
			...options,
			code: options?.code ?? -32000,
			docsPath: options?.docsPath ?? "/crypto/webauthn-p256#error-handling",
		});
		this.name = "CreateCredentialError";
	}
}

/**
 * Error thrown when the authenticator does not return a usable signature
 *
 * `cause` holds the platform error, such as the `NotAllowedError` a browser
 * raises when the user dismisses the prompt.
 *
 * @see https://voltaire.tevm.sh/crypto/webauthn-p256 for WebAuthnP256 documentation
 * @since 0.8.0
 */
export class SignCredentialError extends CryptoError {
	/** @override @readonly */
	_tag = "SignCredentialError";
	/**
	 * @param {string} message
	 * @param {{code?: number, context?: Record<string, unknown>, docsPath?: string, cause?: Error}} [options]
	 */
	constructor(message, options) {
		super(message, {
			...options,
			code: options?.code ?? -32000,
			docsPath: options?.docsPath ?? "/crypto/webauthn-p256#error-handling",
		});
		this.name = "SignCredentialError";
	}
}

/**
 * Error thrown when registration data does not hold a P-256 public key
 *
 * @see https://voltaire.tevm.sh/crypto/webauthn-p256 for WebAuthnP256 documentation
 * @since 0.8.0
 */
export class InvalidAttestationError extends CryptoError {
	/** @override @readonly */
	_tag = "InvalidAttestationError";
	/**
	 * @param {string} message
	 * @param {{code?: number, context?: Record<string, unknown>, docsPath?: string, cause?: Error}} [options]
	 */
	constructor(message, options) {
		super(message, {
			...options,
			code: options?.code ?? -32000,
			docsPath: options?.docsPath ?? "/crypto/webauthn-p256#error-handling",
		});
		this.name = "InvalidAttestationError";
	}
}
