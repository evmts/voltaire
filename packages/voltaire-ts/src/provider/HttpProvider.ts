/**
 * HTTP Provider
 *
 * EIP-1193 compliant JSON-RPC provider using HTTP transport with fetch API.
 * Supports configurable timeout and retries.
 *
 * @module provider/HttpProvider
 */

import { JsonRpcErrorCode } from "../jsonrpc/types.js";
import { ProviderRpcError } from "./events/ProviderRpcError.js";
import type { Provider } from "./Provider.js";
import {
	type ProviderEvent,
	type ProviderEventListener,
	type ProviderEventMap,
	ProviderRpcErrorCode,
	type RequestArguments,
	type RpcError,
} from "./types.js";

const RETRIABLE_HTTP_STATUS = new Set([408, 429, 502, 503, 504]);

class RetriableProviderError extends ProviderRpcError {
	readonly retriable = true;
}

/** HTTP 429. The server refused the request, so it had no effect. */
class RateLimitedError extends RetriableProviderError {}

/**
 * After a timeout or gateway error the node may have accepted the transaction.
 * A repeat then creates another one where the node picks the nonce. For a raw
 * transaction it fails with "already known", which reads as a rejection.
 */
const UNSAFE_TO_RESEND: ReadonlySet<string> = new Set([
	"eth_sendTransaction",
	"eth_sendRawTransaction",
	"personal_sendTransaction",
	"wallet_sendCalls",
]);

/**
 * Decide whether a failed request may be sent again.
 *
 * Definite RPC and HTTP errors (for example -32601, 400 or 401) are final.
 */
function mayResend(method: string, error: unknown): boolean {
	if (
		error instanceof ProviderRpcError &&
		!(error instanceof RetriableProviderError)
	) {
		return false;
	}
	return !UNSAFE_TO_RESEND.has(method) || error instanceof RateLimitedError;
}

function isRpcError(error: unknown): error is RpcError {
	return (
		typeof error === "object" &&
		error !== null &&
		"code" in error &&
		typeof error.code === "number" &&
		Number.isInteger(error.code) &&
		"message" in error &&
		typeof error.message === "string"
	);
}

function httpErrorCode(status: number): number {
	switch (status) {
		case 401:
		case 403:
			return ProviderRpcErrorCode.Unauthorized;
		case 429:
			return JsonRpcErrorCode.LIMIT_EXCEEDED;
		case 408:
		case 502:
		case 503:
		case 504:
			return JsonRpcErrorCode.RESOURCE_UNAVAILABLE;
		default:
			return JsonRpcErrorCode.INTERNAL_ERROR;
	}
}

async function readResponseJson(response: Response): Promise<{
	json: { id?: unknown; result?: unknown; error?: unknown } | null;
	bodyText: string;
}> {
	if (typeof response.text === "function") {
		const bodyText = await response.text();
		try {
			return { json: JSON.parse(bodyText), bodyText };
		} catch {
			return { json: null, bodyText };
		}
	}
	try {
		const json = (await response.json()) as {
			id?: unknown;
			result?: unknown;
			error?: unknown;
		} | null;
		return { json, bodyText: "" };
	} catch {
		return { json: null, bodyText: "" };
	}
}

/**
 * HTTP configuration options
 */
export interface HttpProviderOptions {
	/** JSON-RPC endpoint URL */
	url: string;
	/** Optional HTTP headers */
	headers?: Record<string, string>;
	/** Default request timeout in ms */
	timeout?: number;
	/** Default retry attempts */
	retry?: number;
	/** Default retry delay in ms */
	retryDelay?: number;
}

/**
 * HTTP Provider implementation
 *
 * EIP-1193 compliant provider using HTTP transport via fetch API.
 * Throws RpcError on failures.
 *
 * @example
 * ```typescript
 * const provider = new HttpProvider({
 *   url: 'https://eth.example.com',
 *   timeout: 30000
 * });
 *
 * const blockNumber = await provider.request({
 *   method: 'eth_blockNumber',
 *   params: []
 * });
 * ```
 */
export class HttpProvider implements Provider {
	private url: string;
	private headers: Record<string, string>;
	private defaultTimeout: number;
	private defaultRetry: number;
	private defaultRetryDelay: number;
	private requestIdCounter = 0;
	private eventListeners: Map<ProviderEvent, Set<ProviderEventListener>> =
		new Map();

	constructor(options: HttpProviderOptions | string) {
		if (typeof options === "string") {
			this.url = options;
			this.headers = { "Content-Type": "application/json" };
			this.defaultTimeout = 30000;
			this.defaultRetry = 3;
			this.defaultRetryDelay = 1000;
		} else {
			this.url = options.url;
			this.headers = {
				"Content-Type": "application/json",
				...options.headers,
			};
			this.defaultTimeout = options.timeout ?? 30000;
			this.defaultRetry = options.retry ?? 3;
			this.defaultRetryDelay = options.retryDelay ?? 1000;
		}
	}

	/**
	 * Validate HTTP response status and JSON-RPC envelope.
	 */
	private validateRpcResponse(
		response: Response,
		json: { id?: unknown; result?: unknown; error?: unknown } | null,
		bodyText: string,
		requestId: number,
	): unknown {
		const TransientError =
			response.status === 429 ? RateLimitedError : RetriableProviderError;
		if (json === null && response.ok) {
			throw new ProviderRpcError(
				JsonRpcErrorCode.PARSE_ERROR,
				"Invalid JSON in RPC response",
			);
		}
		if (json && isRpcError(json.error)) {
			const { code, message, data } = json.error;
			// Rate limiters attach a JSON-RPC error body, but the status still marks
			// the failure as transient.
			if (RETRIABLE_HTTP_STATUS.has(response.status)) {
				throw new TransientError(code, message, data);
			}
			throw new ProviderRpcError(code, message, data);
		}
		if (!response.ok) {
			const code = httpErrorCode(response.status);
			const message = response.statusText
				? `HTTP ${response.status}: ${response.statusText}`
				: `HTTP ${response.status}`;
			const data = { status: response.status, body: bodyText };
			if (RETRIABLE_HTTP_STATUS.has(response.status)) {
				throw new TransientError(code, message, data);
			}
			throw new ProviderRpcError(code, message, data);
		}
		if (
			typeof json !== "object" ||
			json === null ||
			Array.isArray(json) ||
			!("result" in json) ||
			(json.id !== undefined && json.id !== null && json.id !== requestId)
		) {
			throw new ProviderRpcError(
				JsonRpcErrorCode.INTERNAL_ERROR,
				"Invalid JSON-RPC response format",
			);
		}
		return json.result;
	}

	/**
	 * Execute single fetch attempt with timeout
	 */
	private async executeRequest(
		body: string,
		requestId: number,
		timeout: number,
	): Promise<unknown> {
		const controller = new AbortController();
		let timeoutId: ReturnType<typeof setTimeout> | undefined;
		const timeoutPromise = new Promise<never>((_, reject) => {
			timeoutId = setTimeout(() => {
				controller.abort();
				reject(
					new RetriableProviderError(
						JsonRpcErrorCode.RESOURCE_UNAVAILABLE,
						`Request timeout after ${timeout}ms`,
					),
				);
			}, timeout);
		});

		const fetchAndRead = (async () => {
			const response = await fetch(this.url, {
				method: "POST",
				headers: this.headers,
				body,
				signal: controller.signal,
			});
			const { json, bodyText } = await readResponseJson(response);
			return { response, json, bodyText };
		})();
		fetchAndRead.catch(() => {});

		try {
			const { response, json, bodyText } = await Promise.race([
				fetchAndRead,
				timeoutPromise,
			]);
			return this.validateRpcResponse(response, json, bodyText, requestId);
		} catch (error) {
			if (error instanceof RetriableProviderError) throw error;
			if (controller.signal.aborted) {
				throw new RetriableProviderError(
					JsonRpcErrorCode.RESOURCE_UNAVAILABLE,
					`Request timeout after ${timeout}ms`,
				);
			}
			throw error;
		} finally {
			if (timeoutId !== undefined) clearTimeout(timeoutId);
		}
	}

	/**
	 * EIP-1193 request method
	 * Submits JSON-RPC request and returns result or throws ProviderRpcError
	 */
	async request(args: RequestArguments): Promise<unknown> {
		const { method, params } = args;
		const paramsValue = params ?? [];
		const requestId = ++this.requestIdCounter;
		const body = JSON.stringify({
			jsonrpc: "2.0",
			id: requestId,
			method,
			params: paramsValue,
		});

		let lastError: unknown;

		for (let attempt = 0; attempt <= this.defaultRetry; attempt++) {
			try {
				return await this.executeRequest(body, requestId, this.defaultTimeout);
			} catch (error) {
				lastError = error;
				if (!mayResend(method, error)) break;
				if (attempt < this.defaultRetry) {
					await new Promise((resolve) =>
						setTimeout(resolve, this.defaultRetryDelay),
					);
				}
			}
		}

		if (lastError instanceof RetriableProviderError) {
			throw new ProviderRpcError(
				lastError.code,
				lastError.message,
				lastError.data,
			);
		}
		if (lastError instanceof ProviderRpcError) throw lastError;

		throw new ProviderRpcError(
			ProviderRpcErrorCode.Disconnected,
			lastError instanceof Error ? lastError.message : "Request failed",
		);
	}

	/**
	 * Register event listener
	 */
	on<E extends ProviderEvent>(
		event: E,
		listener: (...args: ProviderEventMap[E]) => void,
	): this {
		if (!this.eventListeners.has(event)) {
			this.eventListeners.set(event, new Set());
		}
		this.eventListeners.get(event)?.add(listener as ProviderEventListener);
		return this;
	}

	/**
	 * Remove event listener
	 */
	removeListener<E extends ProviderEvent>(
		event: E,
		listener: (...args: ProviderEventMap[E]) => void,
	): this {
		this.eventListeners.get(event)?.delete(listener as ProviderEventListener);
		return this;
	}

	/**
	 * Emit event to all listeners (internal use)
	 *
	 * NOTE: HttpProvider does not emit events as HTTP is stateless.
	 * Events like connect/disconnect/chainChanged are only relevant for
	 * stateful transports like WebSocket. This method is provided for
	 * interface consistency but is not called by HttpProvider.
	 *
	 * For blockchain events (newHeads, logs, etc.), use WebSocketProvider
	 * or polling with eth_newBlockFilter/eth_getFilterChanges.
	 */
	protected emit<E extends ProviderEvent>(
		event: E,
		...args: ProviderEventMap[E]
	): void {
		const listeners = this.eventListeners.get(event);
		if (listeners) {
			listeners.forEach((listener) => {
				listener(...args);
			});
		}
	}
}
