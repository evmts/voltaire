/**
 * WebSocket Provider
 *
 * JSON-RPC provider implementation using WebSocket transport for real-time
 * bidirectional communication. Supports native pub/sub for events.
 *
 * @module provider/WebSocketProvider
 */

import { ProviderRpcError } from "./events/ProviderRpcError.js";
import type { Provider } from "./Provider.js";
import {
	type ProviderEvent,
	type ProviderEventListener,
	type ProviderEventMap,
	type ProviderEvents,
	ProviderRpcErrorCode,
	type RequestArguments,
	type RequestOptions,
	type Response,
	type RpcError,
} from "./types.js";

const MAX_SUBSCRIPTION_QUEUE = 10_000;

interface JsonRpcResponseMessage {
	id?: number;
	result?: unknown;
	error?: RpcError;
}

interface JsonRpcIncomingMessage extends JsonRpcResponseMessage {
	method?: string;
	params?: {
		subscription: string;
		result: unknown;
	};
}

/**
 * WebSocket configuration options
 */
export interface WebSocketProviderOptions {
	/** WebSocket endpoint URL */
	url: string;
	/** WebSocket protocols */
	protocols?: string | string[];
	/** Reconnect automatically on disconnect */
	reconnect?: boolean;
	/** Reconnect delay in ms */
	reconnectDelay?: number;
	/** Max reconnect attempts (0 = infinite) */
	maxReconnectAttempts?: number;
}

/**
 * WebSocket Provider implementation
 *
 * Implements Provider interface using WebSocket transport for real-time
 * communication. Supports native pub/sub subscriptions for events.
 *
 * @example
 * ```typescript
 * const provider = new WebSocketProvider({
 *   url: 'wss://eth.example.com',
 *   reconnect: true
 * });
 *
 * await provider.connect();
 *
 * const blockNumber = await provider.eth_blockNumber();
 * console.log('Block:', blockNumber.result);
 * ```
 */
export class WebSocketProvider implements Provider {
	private url: string;
	private protocols?: string | string[];
	private ws: WebSocket | null = null;
	private connectPromise: Promise<void> | null = null;
	private requestId = 0;
	private pending = new Map<
		number,
		(response: JsonRpcResponseMessage) => void
	>();
	private subscriptions = new Map<
		string,
		Set<{ push: (data: unknown) => void; close: () => void }>
	>();
	private reconnect: boolean;
	private closedByCaller = false;
	private reconnectDelay: number;
	private maxReconnectAttempts: number;
	private reconnectAttempts = 0;
	private reconnectTimeout?: ReturnType<typeof setTimeout>;
	private isConnected = false;
	private eventListeners: Map<ProviderEvent, Set<ProviderEventListener>> =
		new Map();

	constructor(options: WebSocketProviderOptions | string) {
		// Check for WebSocket availability before proceeding
		if (typeof globalThis.WebSocket === "undefined") {
			throw new Error(
				"WebSocket is not available in this environment. " +
					"For Node.js, install a WebSocket polyfill like 'ws' or 'isomorphic-ws' and assign it to globalThis.WebSocket.",
			);
		}

		if (typeof options === "string") {
			this.url = options;
			this.reconnect = true;
			this.reconnectDelay = 5000;
			this.maxReconnectAttempts = 0;
		} else {
			this.url = options.url;
			this.protocols = options.protocols;
			this.reconnect = options.reconnect ?? true;
			this.reconnectDelay = options.reconnectDelay ?? 5000;
			this.maxReconnectAttempts = options.maxReconnectAttempts ?? 0;
		}
	}

	/**
	 * Fail and clear all pending requests (e.g., on close or disconnect).
	 */
	private failPendingRequests(message: string): void {
		const callbacks = Array.from(this.pending.values());
		this.pending.clear();
		const error: RpcError = {
			code: ProviderRpcErrorCode.Disconnected,
			message,
		};
		for (const cb of callbacks) {
			cb({ error });
		}
	}

	/**
	 * Close all active subscription generators on disconnect so consumers do not hang.
	 */
	private closeActiveSubscriptions(): void {
		const groups = Array.from(this.subscriptions.values());
		this.subscriptions.clear();
		for (const group of groups) {
			for (const sub of group) {
				try {
					sub.close();
				} catch {
					// Isolate subscriber cleanup errors
				}
			}
		}
	}

	private handleSubscriptionMessage(params: {
		subscription: string;
		result: unknown;
	}): void {
		if (
			params.subscription === "chain_changed" &&
			typeof params.result === "string"
		) {
			this.emit("chainChanged", params.result);
			return;
		}
		if (
			params.subscription === "accounts_changed" &&
			Array.isArray(params.result)
		) {
			this.emit("accountsChanged", params.result as string[]);
			return;
		}
		this.emit("message", { type: "eth_subscription", data: params });
		const callbacks = this.subscriptions.get(params.subscription);
		if (!callbacks) return;
		for (const sub of callbacks) {
			try {
				sub.push(params.result);
			} catch {
				// Isolate throwing listener
			}
		}
	}

	/**
	 * Parse and dispatch an incoming WebSocket message safely.
	 */
	private handleMessage(rawData: unknown): void {
		let message: JsonRpcIncomingMessage;
		try {
			const parsed = JSON.parse(String(rawData));
			if (typeof parsed !== "object" || parsed === null) return;
			message = parsed as JsonRpcIncomingMessage;
		} catch {
			return;
		}

		if (message.method === "eth_subscription" && message.params) {
			this.handleSubscriptionMessage(message.params);
			return;
		}
		if (
			message.method === "chainChanged" &&
			typeof message.params === "string"
		) {
			this.emit("chainChanged", message.params);
			return;
		}
		if (message.method === "accountsChanged" && Array.isArray(message.params)) {
			this.emit("accountsChanged", message.params as string[]);
			return;
		}
		if (message.id !== undefined) {
			const callback = this.pending.get(message.id);
			if (callback) {
				this.pending.delete(message.id);
				callback(message);
			}
		}
	}

	/**
	 * Handle WebSocket close for the active socket only.
	 */
	private handleClose(socket: WebSocket): void {
		if (this.ws !== socket) return;
		this.ws = null;
		this.isConnected = false;
		this.failPendingRequests("WebSocket connection closed");
		this.closeActiveSubscriptions();

		this.emit(
			"disconnect",
			new ProviderRpcError(
				ProviderRpcErrorCode.Disconnected,
				"WebSocket connection closed",
			),
		);

		if (
			this.reconnect &&
			!this.closedByCaller &&
			(this.maxReconnectAttempts === 0 ||
				this.reconnectAttempts < this.maxReconnectAttempts)
		) {
			this.reconnectAttempts++;
			// A failed connect() can close while an earlier retry is still waiting.
			clearTimeout(this.reconnectTimeout);
			this.reconnectTimeout = setTimeout(() => {
				this.connect().catch(() => {
					// Reconnection failed, next close will retry if attempts remain
				});
			}, this.reconnectDelay);
		}
	}

	/**
	 * Connect to WebSocket server (deduplicates concurrent connect calls).
	 */
	async connect(): Promise<void> {
		if (this.isConnected && this.ws) return;
		if (this.connectPromise) return this.connectPromise;

		this.closedByCaller = false;
		const attempt: Promise<void> = new Promise<void>((resolve, reject) => {
			let settled = false;
			try {
				const socket = new WebSocket(this.url, this.protocols);
				this.ws = socket;

				socket.onopen = () => {
					if (this.ws !== socket) return;
					this.isConnected = true;
					this.reconnectAttempts = 0;
					if (this.reconnectTimeout) {
						clearTimeout(this.reconnectTimeout);
						this.reconnectTimeout = undefined;
					}
					this._request<string>("eth_chainId")
						.then((response) => {
							if (response.result) {
								this.emit("connect", { chainId: response.result });
							}
						})
						.catch(() => {});
					if (!settled) {
						settled = true;
						resolve();
					}
				};

				socket.onmessage = (event) => {
					if (this.ws !== socket) return;
					this.handleMessage(event.data);
				};

				socket.onerror = (error) => {
					if (this.ws !== socket) return;
					if (!this.isConnected && !settled) {
						settled = true;
						reject(error);
					}
				};

				socket.onclose = () => {
					if (!settled) {
						settled = true;
						reject(
							new ProviderRpcError(
								ProviderRpcErrorCode.Disconnected,
								"WebSocket closed before opening",
							),
						);
					}
					this.handleClose(socket);
				};
			} catch (error) {
				if (!settled) {
					settled = true;
					reject(error);
				}
			}
		}).finally(() => {
			if (this.connectPromise === attempt) this.connectPromise = null;
		});
		this.connectPromise = attempt;

		return attempt;
	}

	/**
	 * Disconnect from WebSocket server
	 */
	disconnect(): void {
		this.closedByCaller = true;
		this.connectPromise = null;
		this.reconnectAttempts = 0;
		if (this.reconnectTimeout) {
			clearTimeout(this.reconnectTimeout);
			this.reconnectTimeout = undefined;
		}
		const wasActive = this.isConnected || this.ws !== null;
		this.isConnected = false;
		const socket = this.ws;
		this.ws = null;
		this.failPendingRequests("WebSocket disconnected");
		this.closeActiveSubscriptions();
		if (socket) {
			socket.close();
		}
		if (wasActive) {
			this.emit(
				"disconnect",
				new ProviderRpcError(
					ProviderRpcErrorCode.Disconnected,
					"WebSocket disconnected",
				),
			);
		}
	}

	/**
	 * EIP-1193 request method (public interface)
	 * Submits JSON-RPC request and returns result or throws ProviderRpcError
	 */
	async request(args: RequestArguments): Promise<unknown> {
		const response = await this._request(args.method, args.params);
		if (response.error) {
			throw new ProviderRpcError(
				response.error.code,
				response.error.message,
				response.error.data,
			);
		}
		return response.result;
	}

	/**
	 * Internal request method that handles JSON-RPC communication
	 */
	private async _request<T>(
		method: string,
		params: unknown = [],
		options?: RequestOptions,
		onResult?: (result: T) => void,
	): Promise<Response<T>> {
		if (!this.isConnected || !this.ws) {
			return {
				error: {
					code: ProviderRpcErrorCode.Disconnected,
					message: "WebSocket not connected",
				},
			};
		}

		const timeout = options?.timeout ?? 30000;
		const id = ++this.requestId;

		const request = JSON.stringify({
			jsonrpc: "2.0",
			id,
			method,
			params,
		});

		return new Promise((resolve) => {
			const timeoutId = setTimeout(() => {
				this.pending.delete(id);
				resolve({
					error: {
						code: -32603,
						message: `Request timeout after ${timeout}ms`,
					},
				});
			}, timeout);

			this.pending.set(id, (response) => {
				clearTimeout(timeoutId);
				if (response.error) {
					resolve({ error: response.error });
				} else {
					const result = response.result as T;
					onResult?.(result);
					resolve({ result });
				}
			});

			try {
				this.ws?.send(request);
			} catch (err) {
				clearTimeout(timeoutId);
				this.pending.delete(id);
				resolve({
					error: {
						code: ProviderRpcErrorCode.Disconnected,
						message:
							err instanceof Error
								? err.message
								: "Failed to send WebSocket message",
					},
				});
			}
		});
	}

	/**
	 * Subscribe to WebSocket event.
	 *
	 * `onSubscribed` runs while the reply is being handled, before any later
	 * message. Some WebSocket implementations deliver the first notification in
	 * the same tick, before the returned promise settles.
	 */
	private async subscribe(
		method: string,
		params: readonly unknown[],
		onSubscribed: (subscriptionId: string) => void,
	): Promise<string> {
		const response = await this._request<string>(
			"eth_subscribe",
			[method, ...params],
			undefined,
			onSubscribed,
		);
		if (response.error) {
			throw new Error(response.error.message);
		}
		// biome-ignore lint/style/noNonNullAssertion: result exists if no error
		return response.result!;
	}

	/**
	 * Unsubscribe from WebSocket event
	 */
	private async unsubscribe(subscriptionId: string): Promise<void> {
		await this._request("eth_unsubscribe", [subscriptionId]);
		this.subscriptions.delete(subscriptionId);
	}

	/**
	 * Register event listener (EIP-1193)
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
	 * Remove event listener (EIP-1193)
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

	// ============================================================================
	// eth Methods (same as HttpProvider)
	// ============================================================================

	eth_accounts(options?: RequestOptions) {
		return this._request<string[]>("eth_accounts", [], options);
	}

	eth_blobBaseFee(options?: RequestOptions) {
		return this._request<string>("eth_blobBaseFee", [], options);
	}

	eth_blockNumber(options?: RequestOptions) {
		return this._request<string>("eth_blockNumber", [], options);
	}

	eth_call(
		params: Record<string, unknown>,
		blockTag = "latest",
		options?: RequestOptions,
	) {
		return this._request<string>("eth_call", [params, blockTag], options);
	}

	eth_chainId(options?: RequestOptions) {
		return this._request<string>("eth_chainId", [], options);
	}

	eth_coinbase(options?: RequestOptions) {
		return this._request<string>("eth_coinbase", [], options);
	}

	eth_createAccessList(
		params: Record<string, unknown>,
		blockTag = "latest",
		options?: RequestOptions,
	) {
		return this._request<unknown>(
			"eth_createAccessList",
			[params, blockTag],
			options,
		);
	}

	eth_estimateGas(params: Record<string, unknown>, options?: RequestOptions) {
		return this._request<string>("eth_estimateGas", [params], options);
	}

	eth_feeHistory(
		blockCount: string,
		newestBlock: string,
		rewardPercentiles?: number[],
		options?: RequestOptions,
	) {
		const params = rewardPercentiles
			? [blockCount, newestBlock, rewardPercentiles]
			: [blockCount, newestBlock];
		return this._request<unknown>("eth_feeHistory", params, options);
	}

	eth_gasPrice(options?: RequestOptions) {
		return this._request<string>("eth_gasPrice", [], options);
	}

	eth_getBalance(
		address: string,
		blockTag = "latest",
		options?: RequestOptions,
	) {
		return this._request<string>(
			"eth_getBalance",
			[address, blockTag],
			options,
		);
	}

	eth_getBlockByHash(
		blockHash: string,
		fullTransactions = false,
		options?: RequestOptions,
	) {
		return this._request<unknown>(
			"eth_getBlockByHash",
			[blockHash, fullTransactions],
			options,
		);
	}

	eth_getBlockByNumber(
		blockTag: string,
		fullTransactions = false,
		options?: RequestOptions,
	) {
		return this._request<unknown>(
			"eth_getBlockByNumber",
			[blockTag, fullTransactions],
			options,
		);
	}

	eth_getBlockReceipts(blockTag: string, options?: RequestOptions) {
		return this._request<unknown[]>(
			"eth_getBlockReceipts",
			[blockTag],
			options,
		);
	}

	eth_getBlockTransactionCountByHash(
		blockHash: string,
		options?: RequestOptions,
	) {
		return this._request<string>(
			"eth_getBlockTransactionCountByHash",
			[blockHash],
			options,
		);
	}

	eth_getBlockTransactionCountByNumber(
		blockTag: string,
		options?: RequestOptions,
	) {
		return this._request<string>(
			"eth_getBlockTransactionCountByNumber",
			[blockTag],
			options,
		);
	}

	eth_getCode(address: string, blockTag = "latest", options?: RequestOptions) {
		return this._request<string>("eth_getCode", [address, blockTag], options);
	}

	eth_getFilterChanges(filterId: string, options?: RequestOptions) {
		return this._request<unknown[]>(
			"eth_getFilterChanges",
			[filterId],
			options,
		);
	}

	eth_getFilterLogs(filterId: string, options?: RequestOptions) {
		return this._request<unknown[]>("eth_getFilterLogs", [filterId], options);
	}

	eth_getLogs(params: Record<string, unknown>, options?: RequestOptions) {
		return this._request<unknown[]>("eth_getLogs", [params], options);
	}

	eth_getProof(
		address: string,
		storageKeys: string[],
		blockTag = "latest",
		options?: RequestOptions,
	) {
		return this._request<unknown>(
			"eth_getProof",
			[address, storageKeys, blockTag],
			options,
		);
	}

	eth_getStorageAt(
		address: string,
		position: string,
		blockTag = "latest",
		options?: RequestOptions,
	) {
		return this._request<string>(
			"eth_getStorageAt",
			[address, position, blockTag],
			options,
		);
	}

	eth_getTransactionByBlockHashAndIndex(
		blockHash: string,
		index: string,
		options?: RequestOptions,
	) {
		return this._request<unknown>(
			"eth_getTransactionByBlockHashAndIndex",
			[blockHash, index],
			options,
		);
	}

	eth_getTransactionByBlockNumberAndIndex(
		blockTag: string,
		index: string,
		options?: RequestOptions,
	) {
		return this._request<unknown>(
			"eth_getTransactionByBlockNumberAndIndex",
			[blockTag, index],
			options,
		);
	}

	eth_getTransactionByHash(txHash: string, options?: RequestOptions) {
		return this._request<unknown>(
			"eth_getTransactionByHash",
			[txHash],
			options,
		);
	}

	eth_getTransactionCount(
		address: string,
		blockTag = "latest",
		options?: RequestOptions,
	) {
		return this._request<string>(
			"eth_getTransactionCount",
			[address, blockTag],
			options,
		);
	}

	eth_getTransactionReceipt(txHash: string, options?: RequestOptions) {
		return this._request<unknown>(
			"eth_getTransactionReceipt",
			[txHash],
			options,
		);
	}

	eth_getUncleCountByBlockHash(blockHash: string, options?: RequestOptions) {
		return this._request<string>(
			"eth_getUncleCountByBlockHash",
			[blockHash],
			options,
		);
	}

	eth_getUncleCountByBlockNumber(blockTag: string, options?: RequestOptions) {
		return this._request<string>(
			"eth_getUncleCountByBlockNumber",
			[blockTag],
			options,
		);
	}

	eth_maxPriorityFeePerGas(options?: RequestOptions) {
		return this._request<string>("eth_maxPriorityFeePerGas", [], options);
	}

	eth_newBlockFilter(options?: RequestOptions) {
		return this._request<string>("eth_newBlockFilter", [], options);
	}

	eth_newFilter(params: Record<string, unknown>, options?: RequestOptions) {
		return this._request<string>("eth_newFilter", [params], options);
	}

	eth_newPendingTransactionFilter(options?: RequestOptions) {
		return this._request<string>(
			"eth_newPendingTransactionFilter",
			[],
			options,
		);
	}

	eth_sendRawTransaction(signedTx: string, options?: RequestOptions) {
		return this._request<string>("eth_sendRawTransaction", [signedTx], options);
	}

	eth_sendTransaction(
		params: Record<string, unknown>,
		options?: RequestOptions,
	) {
		return this._request<string>("eth_sendTransaction", [params], options);
	}

	eth_sign(address: string, data: string, options?: RequestOptions) {
		return this._request<string>("eth_sign", [address, data], options);
	}

	eth_signTransaction(
		params: Record<string, unknown>,
		options?: RequestOptions,
	) {
		return this._request<string>("eth_signTransaction", [params], options);
	}

	eth_simulateV1(params: Record<string, unknown>, options?: RequestOptions) {
		return this._request<unknown>("eth_simulateV1", [params], options);
	}

	eth_syncing(options?: RequestOptions) {
		return this._request<unknown>("eth_syncing", [], options);
	}

	eth_uninstallFilter(filterId: string, options?: RequestOptions) {
		return this._request<boolean>("eth_uninstallFilter", [filterId], options);
	}

	// ============================================================================
	// debug Methods
	// ============================================================================

	debug_traceTransaction(
		txHash: string,
		traceOptions?: Record<string, unknown>,
		options?: RequestOptions,
	) {
		const params: unknown[] = traceOptions ? [txHash, traceOptions] : [txHash];
		return this._request<unknown>("debug_traceTransaction", params, options);
	}

	debug_traceBlockByNumber(
		blockTag: string,
		traceOptions?: Record<string, unknown>,
		options?: RequestOptions,
	) {
		const params: unknown[] = traceOptions
			? [blockTag, traceOptions]
			: [blockTag];
		return this._request<unknown[]>(
			"debug_traceBlockByNumber",
			params,
			options,
		);
	}

	debug_traceBlockByHash(
		blockHash: string,
		traceOptions?: Record<string, unknown>,
		options?: RequestOptions,
	) {
		const params: unknown[] = traceOptions
			? [blockHash, traceOptions]
			: [blockHash];
		return this._request<unknown[]>("debug_traceBlockByHash", params, options);
	}

	debug_traceCall(
		params: Record<string, unknown>,
		blockTag = "latest",
		traceOptions?: Record<string, unknown>,
		options?: RequestOptions,
	) {
		const rpcParams: unknown[] = traceOptions
			? [params, blockTag, traceOptions]
			: [params, blockTag];
		return this._request<unknown>("debug_traceCall", rpcParams, options);
	}

	debug_getRawBlock(blockTag: string, options?: RequestOptions) {
		return this._request<string>("debug_getRawBlock", [blockTag], options);
	}

	// ============================================================================
	// engine Methods
	// ============================================================================

	engine_newPayloadV1(
		payload: Record<string, unknown>,
		options?: RequestOptions,
	) {
		return this._request<unknown>("engine_newPayloadV1", [payload], options);
	}

	engine_newPayloadV2(
		payload: Record<string, unknown>,
		options?: RequestOptions,
	) {
		return this._request<unknown>("engine_newPayloadV2", [payload], options);
	}

	engine_newPayloadV3(
		payload: Record<string, unknown>,
		expectedBlobVersionedHashes?: string[],
		parentBeaconBlockRoot?: string,
		options?: RequestOptions,
	) {
		const params: unknown[] = [payload];
		if (expectedBlobVersionedHashes) params.push(expectedBlobVersionedHashes);
		if (parentBeaconBlockRoot) params.push(parentBeaconBlockRoot);
		return this._request<unknown>("engine_newPayloadV3", params, options);
	}

	engine_forkchoiceUpdatedV1(
		forkchoiceState: Record<string, unknown>,
		payloadAttributes?: Record<string, unknown>,
		options?: RequestOptions,
	) {
		const params: unknown[] = payloadAttributes
			? [forkchoiceState, payloadAttributes]
			: [forkchoiceState];
		return this._request<unknown>(
			"engine_forkchoiceUpdatedV1",
			params,
			options,
		);
	}

	engine_forkchoiceUpdatedV2(
		forkchoiceState: Record<string, unknown>,
		payloadAttributes?: Record<string, unknown>,
		options?: RequestOptions,
	) {
		const params: unknown[] = payloadAttributes
			? [forkchoiceState, payloadAttributes]
			: [forkchoiceState];
		return this._request<unknown>(
			"engine_forkchoiceUpdatedV2",
			params,
			options,
		);
	}

	engine_forkchoiceUpdatedV3(
		forkchoiceState: Record<string, unknown>,
		payloadAttributes?: Record<string, unknown>,
		options?: RequestOptions,
	) {
		const params: unknown[] = payloadAttributes
			? [forkchoiceState, payloadAttributes]
			: [forkchoiceState];
		return this._request<unknown>(
			"engine_forkchoiceUpdatedV3",
			params,
			options,
		);
	}

	engine_getPayloadV1(payloadId: string, options?: RequestOptions) {
		return this._request<unknown>("engine_getPayloadV1", [payloadId], options);
	}

	engine_getPayloadV2(payloadId: string, options?: RequestOptions) {
		return this._request<unknown>("engine_getPayloadV2", [payloadId], options);
	}

	engine_getPayloadV3(payloadId: string, options?: RequestOptions) {
		return this._request<unknown>("engine_getPayloadV3", [payloadId], options);
	}

	engine_getBlobsV1(blobVersionedHashes: string[], options?: RequestOptions) {
		return this._request<unknown[]>(
			"engine_getBlobsV1",
			[blobVersionedHashes],
			options,
		);
	}

	engine_exchangeCapabilities(
		capabilities: string[],
		options?: RequestOptions,
	) {
		return this._request<string[]>(
			"engine_exchangeCapabilities",
			[capabilities],
			options,
		);
	}

	engine_exchangeTransitionConfigurationV1(
		config: Record<string, unknown>,
		options?: RequestOptions,
	) {
		return this._request<unknown>(
			"engine_exchangeTransitionConfigurationV1",
			[config],
			options,
		);
	}

	engine_getPayloadBodiesByHashV1(
		blockHashes: string[],
		options?: RequestOptions,
	) {
		return this._request<unknown[]>(
			"engine_getPayloadBodiesByHashV1",
			[blockHashes],
			options,
		);
	}

	engine_getPayloadBodiesByRangeV1(
		start: string,
		count: string,
		options?: RequestOptions,
	) {
		return this._request<unknown[]>(
			"engine_getPayloadBodiesByRangeV1",
			[start, count],
			options,
		);
	}

	// ============================================================================
	// Events (Native WebSocket subscriptions)
	// ============================================================================

	/**
	 * Create a bounded O(1)-dequeue async generator backed by eth_subscribe.
	 */
	private async *createSubscriptionStream(
		method: string,
		params: readonly unknown[] = [],
	): AsyncGenerator<unknown, void, unknown> {
		const queue: unknown[] = [];
		let head = 0;
		let closed = false;
		let wake: (() => void) | null = null;

		const entry = {
			push: (data: unknown) => {
				if (closed) return;
				if (queue.length - head >= MAX_SUBSCRIPTION_QUEUE) {
					head++;
				}
				queue.push(data);
				if (wake) {
					const fn = wake;
					wake = null;
					fn();
				}
			},
			close: () => {
				closed = true;
				if (wake) {
					const fn = wake;
					wake = null;
					fn();
				}
			},
		};

		const set = new Set([entry]);
		const subscriptionId = await this.subscribe(method, params, (id) => {
			this.subscriptions.set(id, set);
		});

		try {
			while (true) {
				if (head < queue.length) {
					const item = queue[head++];
					if (head > 64 && head * 2 >= queue.length) {
						queue.splice(0, head);
						head = 0;
					}
					yield item;
				} else if (closed) {
					return;
				} else {
					await new Promise<void>((r) => {
						wake = r;
					});
				}
			}
		} finally {
			closed = true;
			set.delete(entry);
			if (this.subscriptions.get(subscriptionId) === set) {
				this.subscriptions.delete(subscriptionId);
				if (this.isConnected) {
					await this.unsubscribe(subscriptionId).catch(() => {});
				}
			}
		}
	}

	events: ProviderEvents = {
		newHeads: () => this.createSubscriptionStream("newHeads"),
		logs: (params?: Record<string, unknown>) =>
			this.createSubscriptionStream("logs", params ? [params] : []),
		newPendingTransactions: () =>
			this.createSubscriptionStream("newPendingTransactions"),
		syncing: () => this.createSubscriptionStream("syncing"),
	};
}
