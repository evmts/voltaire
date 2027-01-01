/**
 * Validate a SIWE message structure and timestamps
 *
 * @see https://voltaire.tevm.sh/primitives/siwe for SIWE documentation
 * @since 0.0.0
 * @param {import('./SiweMessageType.js').SiweMessageType} message - Message to validate
 * @param {Object} [options] - Validation options
 * @param {Date} [options.now] - Current time for timestamp checks (defaults to now)
 * @returns {import('./SiweMessageType.js').ValidationResult} Validation result with error details if invalid
 * @throws {never}
 * @example
 * ```javascript
 * import * as Siwe from './primitives/Siwe/index.js';
 * const result = Siwe.validate(message);
 * if (!result.valid) {
 *   console.error(result.error.message);
 * }
 * ```
 */
export function validate(message, options) {
	// Run legacy validation first for detailed error messages
	// (ox validation is too permissive for our use case)
	return validateLegacy(message, options);
}

const SINGLE_LINE_CONTROL_REGEX = /[\r\n]/;
/** RFC 3986 URI scheme */
const SCHEME_REGEX = /^[a-zA-Z][a-zA-Z0-9+\-.]*$/;
const NONCE_ALNUM_REGEX = /^[A-Za-z0-9]{8,}$/;
// RFC 3339 date-time per EIP-4361
const RFC3339_REGEX =
	/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/;

/**
 * @param {string} value
 * @returns {Date | null}
 */
function parseStrictRfc3339(value) {
	if (typeof value !== "string" || !RFC3339_REGEX.test(value)) return null;
	const date = new Date(value);
	return Number.isNaN(date.getTime()) ? null : date;
}

/**
 * @param {import('./SiweMessageType.js').ValidationError['type']} type
 * @param {string} message
 * @returns {import('./SiweMessageType.js').ValidationResult}
 */
function invalid(type, message) {
	return { valid: false, error: { type, message } };
}

/**
 * Validate required SIWE identity fields.
 * @param {import('./SiweMessageType.js').SiweMessageType} message
 * @returns {import('./SiweMessageType.js').ValidationResult | null}
 */
function validateCoreFields(message) {
	if (message.scheme !== undefined && !SCHEME_REGEX.test(message.scheme)) {
		return invalid("invalid_domain", "Invalid URI scheme");
	}
	if (
		!message.domain ||
		message.domain.length === 0 ||
		SINGLE_LINE_CONTROL_REGEX.test(message.domain)
	) {
		return invalid("invalid_domain", "Domain is required");
	}
	if (
		!(message.address instanceof Uint8Array) ||
		message.address.length !== 20
	) {
		return invalid("invalid_address", "Invalid Ethereum address format");
	}
	if (!message.uri || SINGLE_LINE_CONTROL_REGEX.test(message.uri)) {
		return invalid("invalid_uri", "URI is required");
	}
	if (message.version !== "1") {
		return invalid(
			"invalid_version",
			`Invalid version: expected "1", got "${message.version}"`,
		);
	}
	if (!Number.isSafeInteger(message.chainId) || message.chainId < 1) {
		return invalid("invalid_chain_id", "Chain ID must be a positive integer");
	}
	if (!message.nonce || !NONCE_ALNUM_REGEX.test(message.nonce)) {
		return invalid(
			"invalid_nonce",
			"Nonce must be at least 8 characters (alphanumeric)",
		);
	}
	return null;
}

/**
 * Validate optional SIWE text fields against CRLF/LF field-smuggling.
 * @param {import('./SiweMessageType.js').SiweMessageType} message
 * @returns {import('./SiweMessageType.js').ValidationResult | null}
 */
function validateOptionalFields(message) {
	if (
		message.statement !== undefined &&
		(message.statement.includes("\r") || message.statement.includes("\n\n"))
	) {
		return invalid(
			"invalid_domain",
			"Statement must not contain carriage returns or blank lines",
		);
	}
	if (
		message.requestId !== undefined &&
		SINGLE_LINE_CONTROL_REGEX.test(message.requestId)
	) {
		return invalid("invalid_uri", "Request ID must not contain line breaks");
	}
	if (
		message.resources?.some((resource) =>
			SINGLE_LINE_CONTROL_REGEX.test(resource),
		)
	) {
		return invalid("invalid_uri", "Resources must not contain line breaks");
	}
	return null;
}

/**
 * Validate required string fields & reject CRLF/LF field-smuggling characters.
 * @param {import('./SiweMessageType.js').SiweMessageType} message
 * @returns {import('./SiweMessageType.js').ValidationResult | null}
 */
function validateFields(message) {
	return validateCoreFields(message) ?? validateOptionalFields(message);
}

/**
 * @param {import('./SiweMessageType.js').SiweMessageType} message
 * @param {Object} [options]
 * @param {Date} [options.now]
 * @returns {import('./SiweMessageType.js').ValidationResult}
 */
function validateLegacy(message, options) {
	const fieldError = validateFields(message);
	if (fieldError) return fieldError;

	const now = options?.now || new Date();

	const issuedAt = parseStrictRfc3339(message.issuedAt);
	if (!issuedAt) {
		return {
			valid: false,
			error: {
				type: "invalid_timestamp",
				message: "Invalid issuedAt timestamp",
			},
		};
	}

	if (message.expirationTime) {
		const expirationTime = parseStrictRfc3339(message.expirationTime);
		if (!expirationTime) {
			return {
				valid: false,
				error: {
					type: "invalid_timestamp",
					message: "Invalid expirationTime timestamp",
				},
			};
		}
		if (now >= expirationTime) {
			return {
				valid: false,
				error: { type: "expired", message: "Message has expired" },
			};
		}
	}

	if (message.notBefore) {
		const notBefore = parseStrictRfc3339(message.notBefore);
		if (!notBefore) {
			return {
				valid: false,
				error: {
					type: "invalid_timestamp",
					message: "Invalid notBefore timestamp",
				},
			};
		}
		if (now < notBefore) {
			return {
				valid: false,
				error: {
					type: "not_yet_valid",
					message: "Message is not yet valid",
				},
			};
		}
	}

	return { valid: true };
}
