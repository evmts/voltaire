/**
 * Create JsonRpcRequest from request object or components
 *
 * @param {{ id?: string | number | null; method: string; params?: unknown[] }} request - Request object with id, method, and optional params
 * @returns {import('./JsonRpcRequestType.js').JsonRpcRequestType} JSON-RPC request object
 * @throws {TypeError} If required fields are missing or invalid
 *
 * @example
 * ```typescript
 * import { JsonRpcRequest } from './jsonrpc/JsonRpcRequest/index.js';
 *
 * // Simple request
 * const req1 = JsonRpcRequest.from({
 *   id: 1,
 *   method: "eth_blockNumber"
 * });
 *
 * // Request with params
 * const req2 = JsonRpcRequest.from({
 *   id: "abc-123",
 *   method: "eth_getBalance",
 *   params: ["0x123...", "latest"]
 * });
 * ```
 */
export function from(request) {
	if (!request || typeof request !== "object") {
		throw new TypeError("Request must be an object");
	}

	// Validate id
	const { id, method, params } = request;

	if (
		typeof id !== "string" &&
		id !== null &&
		id !== undefined &&
		!(typeof id === "number" && Number.isFinite(id))
	) {
		throw new TypeError("Request id must be string, finite number, or null");
	}

	// Validate method
	if (typeof method !== "string") {
		throw new TypeError("Request method must be a string");
	}

	/** @type {*} */
	const result = {
		jsonrpc: "2.0",
		id: id === undefined ? null : id,
		method,
	};

	if (params !== undefined) {
		result.params = params;
	}

	return result;
}
