/**
 * @param {unknown} id
 */
function assertValidResponseId(id) {
	if (
		typeof id !== "string" &&
		id !== null &&
		id !== undefined &&
		!(typeof id === "number" && Number.isFinite(id))
	) {
		throw new TypeError("Response id must be string, finite number, or null");
	}
}

/**
 * @param {unknown} error
 */
function normalizeErrorObject(error) {
	if (!error || typeof error !== "object") {
		throw new TypeError("Response error must be an object");
	}
	const err =
		/** @type {{ code?: unknown; message?: unknown; data?: unknown }} */ (
			error
		);
	if (typeof err.code !== "number" || !Number.isInteger(err.code)) {
		throw new TypeError("Error code must be an integer");
	}
	if (typeof err.message !== "string") {
		throw new TypeError("Error message must be a string");
	}
	return {
		code: err.code,
		message: err.message,
		...(err.data !== undefined && { data: err.data }),
	};
}

/**
 * Create JsonRpcResponse from response object
 *
 * @param {{ id?: string | number | null; result?: unknown; error?: { code: number; message: string; data?: unknown } }} response - Response object with id and either result or error
 * @returns {import('./JsonRpcResponseType.js').JsonRpcResponseType} JSON-RPC response object
 * @throws {TypeError} If required fields are missing or invalid
 *
 * @example
 * ```typescript
 * import { JsonRpcResponse } from './jsonrpc/JsonRpcResponse/index.js';
 *
 * // Success response
 * const res1 = JsonRpcResponse.from({
 *   id: 1,
 *   result: "0x1234567"
 * });
 *
 * // Error response
 * const res2 = JsonRpcResponse.from({
 *   id: 2,
 *   error: {
 *     code: -32601,
 *     message: "Method not found"
 *   }
 * });
 * ```
 */
export function from(response) {
	if (!response || typeof response !== "object") {
		throw new TypeError("Response must be an object");
	}

	const { id, result, error } = response;
	assertValidResponseId(id);

	const hasResult = "result" in response;
	const hasError = "error" in response;
	if (!hasResult && !hasError) {
		throw new TypeError("Response must have either result or error");
	}
	if (hasResult && hasError) {
		throw new TypeError("Response cannot have both result and error");
	}

	const base = { jsonrpc: "2.0", id: id ?? null };
	if (hasResult) {
		return /** @type {import('./JsonRpcResponseType.js').JsonRpcResponseType} */ ({
			...base,
			result,
		});
	}

	return /** @type {import('./JsonRpcResponseType.js').JsonRpcResponseType} */ ({
		...base,
		error: normalizeErrorObject(error),
	});
}
