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

interface RpcCompletion {
	notification: boolean;
	outcome: "success" | "error";
	durationMs: number;
}

type RpcObserver = (event: RpcCompletion) => void | Promise<void>;

export interface JsonRpcServerConfig {
	port?: number;
	host?: string;
	maxRequestSize?: number; // bytes
	onError?: (error: Error) => void;
	/** Reports handler time once per dispatch. Reply encoding failures count as errors. */
	onRpcComplete?: RpcObserver;
}

interface Dispatch {
	handler: RpcHandler;
	onRpcComplete: RpcObserver | undefined;
}

// Keep telemetry outside the JSON-RPC payload. Unobserved replies need no wrapper.
interface ObservedReply {
	response: JsonRpcResponse;
	observe: RpcObserver;
	durationMs: number;
}

type Reply = JsonRpcResponse | ObservedReply;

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
function encodeResponse(reply: Reply): string {
	const response = "response" in reply ? reply.response : reply;
	let outcome: RpcCompletion["outcome"] = "error";
	try {
		const body = JSON.stringify(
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
		if (!response.error) outcome = "success";
		return body;
	} catch {
		return JSON.stringify(createErrorResponse(response.id, internalError));
	} finally {
		if ("response" in reply) {
			void reportCompletion(reply.observe, {
				notification: false,
				outcome,
				durationMs: reply.durationMs,
			});
		}
	}
}

function writeJson(
	res: ServerResponse,
	status: number,
	payload: Reply | Reply[],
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
	dispatch: Dispatch,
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

	const response = await handleRequest(body, dispatch);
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
		onRpcComplete,
	} = config;

	const dispatch = { handler, onRpcComplete };
	const server = createServer((req, res) => {
		void handleHttpRequest(req, res, dispatch, maxRequestSize);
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

async function reportCompletion(
	observe: RpcObserver,
	event: RpcCompletion,
): Promise<void> {
	try {
		await observe(event);
	} catch {
		// Observer failures must never change the response or escape as rejections.
	}
}

async function handleSingleRequest(
	request: unknown,
	{ handler, onRpcComplete }: Dispatch,
): Promise<Reply | null> {
	if (!isValidRequest(request)) {
		return createErrorResponse(extractSafeId(request), {
			code: JsonRpcErrorCode.INVALID_REQUEST,
			message: "Invalid request format",
		});
	}

	let value: unknown;
	let outcome: RpcCompletion["outcome"] = "success";
	const start = onRpcComplete ? performance.now() : 0;
	try {
		value = await handler.handle(request.method, request.params ?? []);
	} catch (error) {
		value = error;
		outcome = "error";
	}
	// Stop timing before normalization, waiting for batch peers, or encoding.
	const durationMs = onRpcComplete ? Math.max(0, performance.now() - start) : 0;
	if (request.id === undefined) {
		if (onRpcComplete) {
			void reportCompletion(onRpcComplete, {
				notification: true,
				outcome,
				durationMs,
			});
		}
		return null;
	}

	let response: JsonRpcResponse;
	if (outcome === "success") {
		response = createSuccessResponse(request.id, value);
	} else {
		// A handler may throw an object whose properties are themselves getters.
		try {
			response = createErrorResponse(request.id, toJsonRpcError(value));
		} catch {
			response = createErrorResponse(request.id, internalError);
		}
	}
	return onRpcComplete
		? { response, observe: onRpcComplete, durationMs }
		: response;
}

/**
 * Handle JSON-RPC single or batch request
 */
async function handleRequest(
	body: string,
	dispatch: Dispatch,
): Promise<Reply | Reply[] | null> {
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
				parsed.map((item) => handleSingleRequest(item, dispatch)),
			)
		).filter((r): r is Reply => r !== null);
		return responses.length === 0 ? null : responses;
	}

	return handleSingleRequest(parsed, dispatch);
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
