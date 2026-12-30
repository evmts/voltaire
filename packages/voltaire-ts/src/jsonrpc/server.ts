/**
 * JSON-RPC 2.0 HTTP Server
 *
 * Provides HTTP interface for state-manager and blockchain operations
 */

import type { IncomingMessage, ServerResponse } from "node:http";
import { createServer } from "node:http";
import type {
	JsonRpcError,
	JsonRpcRequest,
	JsonRpcResponse,
	RpcHandler,
} from "./types.js";
import { JsonRpcErrorCode } from "./types.js";

export interface JsonRpcServerConfig {
	port?: number;
	host?: string;
	maxRequestSize?: number; // bytes
	onError?: (error: Error) => void;
}

class PayloadTooLargeError extends Error {
	constructor(maxSize: number) {
		super(`Request too large (max ${maxSize} bytes)`);
		this.name = "PayloadTooLargeError";
	}
}

const internalError = {
	code: JsonRpcErrorCode.INTERNAL_ERROR,
	message: "Internal error",
};

// Encode once per reply so a bad handler value cannot invalidate its batch.
function encodeResponse(response: JsonRpcResponse): string {
	try {
		return JSON.stringify(
			response,
			function (this: unknown, key, value: unknown) {
				// The replacer sees the value after toJSON. Optional nested properties
				// can be omitted, but a successful reply must have its own result.
				if (
					this === response &&
					key === "result" &&
					(value === undefined ||
						typeof value === "function" ||
						typeof value === "symbol")
				) {
					throw new TypeError("Missing JSON-RPC result");
				}
				return value;
			},
		);
	} catch {
		return JSON.stringify(createErrorResponse(response.id, internalError));
	}
}

function writeJson(
	res: ServerResponse,
	status: number,
	payload: JsonRpcResponse | JsonRpcResponse[],
): void {
	const body = Array.isArray(payload)
		? `[${payload.map(encodeResponse).join(",")}]`
		: encodeResponse(payload);
	res.writeHead(status, { "Content-Type": "application/json" });
	res.end(body);
}

async function handleHttpRequest(
	req: IncomingMessage,
	res: ServerResponse,
	handler: RpcHandler,
	maxRequestSize: number,
): Promise<void> {
	res.setHeader("Access-Control-Allow-Origin", "*");
	res.setHeader("Access-Control-Allow-Methods", "POST, OPTIONS");
	res.setHeader("Access-Control-Allow-Headers", "Content-Type");

	if (req.method === "OPTIONS") {
		res.writeHead(204).end();
		return;
	}

	if (req.method !== "POST") {
		writeJson(
			res,
			405,
			createErrorResponse(null, {
				code: JsonRpcErrorCode.INVALID_REQUEST,
				message: "Method not allowed. Use POST.",
			}),
		);
		return;
	}

	let body: string;
	try {
		body = await readBody(req, maxRequestSize);
	} catch (error) {
		if (error instanceof PayloadTooLargeError) {
			res.setHeader("Connection", "close");
			writeJson(
				res,
				413,
				createErrorResponse(null, {
					code: JsonRpcErrorCode.INVALID_REQUEST,
					message: error.message,
				}),
			);
			return;
		}
		writeJson(
			res,
			200,
			createErrorResponse(null, {
				code: JsonRpcErrorCode.PARSE_ERROR,
				message: error instanceof Error ? error.message : "Parse error",
			}),
		);
		return;
	}

	const response = await handleRequest(body, handler);
	if (response === null) {
		res.writeHead(204).end();
		return;
	}
	writeJson(res, 200, response);
}

/**
 * Create JSON-RPC 2.0 HTTP server
 *
 * @param handler - RPC method handler
 * @param config - Server configuration
 * @returns HTTP server instance
 */
export function createJsonRpcServer(
	handler: RpcHandler,
	config: JsonRpcServerConfig = {},
) {
	const {
		port = 8545,
		host = "127.0.0.1",
		maxRequestSize = 1024 * 1024, // 1MB
		onError,
	} = config;

	const server = createServer((req, res) => {
		void handleHttpRequest(req, res, handler, maxRequestSize);
	});

	if (onError) {
		server.on("error", onError);
	}

	server.listen(port, host);

	const getBoundPort = (): number => {
		const address = server.address();
		if (address && typeof address === "object") {
			return address.port;
		}
		return port;
	};

	return {
		server,
		get port() {
			return getBoundPort();
		},
		host,
		get url() {
			return `http://${host}:${getBoundPort()}`;
		},
		close: () =>
			new Promise<void>((resolve) => {
				server.close(() => resolve());
			}),
	};
}

/**
 * Read request body safely preserving multi-byte UTF-8 sequences
 */
async function readBody(
	req: IncomingMessage,
	maxSize: number,
): Promise<string> {
	return new Promise((resolve, reject) => {
		const chunks: Buffer[] = [];
		let size = 0;
		let rejected = false;

		req.on("data", (chunk: Buffer | string) => {
			if (rejected) return;
			const buf = typeof chunk === "string" ? Buffer.from(chunk) : chunk;
			size += buf.length;
			if (size > maxSize) {
				rejected = true;
				req.pause();
				reject(new PayloadTooLargeError(maxSize));
				return;
			}
			chunks.push(buf);
		});

		req.on("end", () => {
			if (!rejected) {
				resolve(Buffer.concat(chunks, size).toString("utf8"));
			}
		});
		req.on("error", (err) => {
			if (!rejected) {
				rejected = true;
				reject(err);
			}
		});
	});
}

function extractSafeId(request: unknown): number | string | null {
	if (typeof request !== "object" || request === null || !("id" in request)) {
		return null;
	}
	const id = (request as { id?: unknown }).id;
	if (id === null || typeof id === "string") return id;
	if (typeof id === "number" && Number.isFinite(id)) return id;
	return null;
}

function toJsonRpcError(error: unknown): JsonRpcError {
	if (
		typeof error === "object" &&
		error !== null &&
		"code" in error &&
		typeof (error as { code?: unknown }).code === "number" &&
		Number.isInteger((error as { code: number }).code) &&
		"message" in error &&
		typeof (error as { message?: unknown }).message === "string"
	) {
		const rpcErr = error as { code: number; message: string; data?: unknown };
		return {
			code: rpcErr.code,
			message: rpcErr.message,
			...(rpcErr.data !== undefined && { data: rpcErr.data }),
		};
	}

	return {
		code: JsonRpcErrorCode.INTERNAL_ERROR,
		message: error instanceof Error ? error.message : "Internal error",
	};
}

async function handleSingleRequest(
	request: unknown,
	handler: RpcHandler,
): Promise<JsonRpcResponse | null> {
	if (!isValidRequest(request)) {
		return createErrorResponse(extractSafeId(request), {
			code: JsonRpcErrorCode.INVALID_REQUEST,
			message: "Invalid request format",
		});
	}

	const isNotification = !("id" in request) || request.id === undefined;

	try {
		const result = await handler.handle(request.method, request.params ?? []);
		if (isNotification) return null;
		return createSuccessResponse(request.id ?? null, result);
	} catch (error) {
		if (isNotification) return null;
		// A handler may throw an object whose properties are themselves getters.
		try {
			return createErrorResponse(request.id ?? null, toJsonRpcError(error));
		} catch {
			return createErrorResponse(request.id ?? null, internalError);
		}
	}
}

/**
 * Handle JSON-RPC single or batch request
 */
async function handleRequest(
	body: string,
	handler: RpcHandler,
): Promise<JsonRpcResponse | JsonRpcResponse[] | null> {
	let parsed: unknown;

	try {
		parsed = JSON.parse(body);
	} catch {
		return createErrorResponse(null, {
			code: JsonRpcErrorCode.PARSE_ERROR,
			message: "Invalid JSON",
		});
	}

	if (Array.isArray(parsed)) {
		if (parsed.length === 0) {
			return createErrorResponse(null, {
				code: JsonRpcErrorCode.INVALID_REQUEST,
				message: "Invalid request format",
			});
		}
		const responses = (
			await Promise.all(
				parsed.map((item) => handleSingleRequest(item, handler)),
			)
		).filter((r): r is JsonRpcResponse => r !== null);
		return responses.length === 0 ? null : responses;
	}

	return handleSingleRequest(parsed, handler);
}

/**
 * Validate JSON-RPC 2.0 request format
 */
function isValidRequest(request: unknown): request is JsonRpcRequest {
	if (
		typeof request !== "object" ||
		request === null ||
		Array.isArray(request)
	) {
		return false;
	}

	const req = request as Partial<JsonRpcRequest>;

	if (req.jsonrpc !== "2.0") return false;
	if (typeof req.method !== "string" || req.method.length === 0) return false;

	if (
		req.params !== undefined &&
		(typeof req.params !== "object" || req.params === null)
	) {
		return false;
	}

	if (req.id !== undefined) {
		if (
			typeof req.id !== "string" &&
			req.id !== null &&
			!(typeof req.id === "number" && Number.isFinite(req.id))
		) {
			return false;
		}
	}

	return true;
}

/**
 * Create success response
 */
function createSuccessResponse(
	id: number | string | null,
	result: unknown,
): JsonRpcResponse {
	return {
		jsonrpc: "2.0",
		result,
		id,
	};
}

/**
 * Create error response
 */
function createErrorResponse(
	id: number | string | null,
	error: JsonRpcError,
): JsonRpcResponse {
	return {
		jsonrpc: "2.0",
		error,
		id,
	};
}
