/**
 * Create JsonRpcError from error object or components
 *
 * @param {{ code: number; message: string; data?: unknown } | number} codeOrError - Error code or full error object
 * @param {string} [message] - Error message (required if first arg is code)
 * @param {unknown} [data] - Optional additional error data
 * @returns {{ code: number; message: string; data?: unknown }} JSON-RPC error object
 * @throws {TypeError} If parameters are invalid
 *
 * @example
 * ```typescript
 * import { JsonRpcError } from './jsonrpc/JsonRpcError/index.js';
 *
 * // From code and message
 * const err1 = JsonRpcError.from(-32601, "Method not found");
 *
 * // With data
 * const err2 = JsonRpcError.from(-32602, "Invalid params", { expected: "number" });
 *
 * // From error object
 * const err3 = JsonRpcError.from({
 *   code: -32700,
 *   message: "Parse error"
 * });
 * ```
 */
export function from(codeOrError, message, data) {
	// If first arg is object, treat as full error
	if (typeof codeOrError === "object" && codeOrError !== null) {
		/** @type {*} */
		const error = codeOrError;
		if (typeof error.code !== "number" || !Number.isInteger(error.code)) {
			throw new TypeError("Error code must be an integer");
		}
		if (typeof error.message !== "string") {
			throw new TypeError("Error message must be a string");
		}
		return {
			code: error.code,
			message: error.message,
			...(error.data !== undefined && { data: error.data }),
		};
	}

	// Otherwise construct from code and message
	if (typeof codeOrError !== "number" || !Number.isInteger(codeOrError)) {
		throw new TypeError("Error code must be an integer");
	}
	if (typeof message !== "string") {
		throw new TypeError("Error message must be a string");
	}

	/** @type {{ code: number; message: string; data?: unknown }} */
	const result = {
		code: codeOrError,
		message,
	};

	if (data !== undefined) {
		result.data = data;
	}

	return result;
}
