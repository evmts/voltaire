/**
 * StateManager TypeScript FFI Bindings
 *
 * Wraps Zig StateManager implementation with async RPC support.
 * Manages pending requests for fork backend async operations.
 *
 * @module state-manager/StateManager
 */

import type { AddressType } from "../../primitives/Address/AddressType.js";
import * as Address from "../../primitives/Address/index.js";
import type { Hex } from "../../primitives/Hex/HexType.js";
import * as HexUtils from "../../primitives/Hex/index.js";
import type { Provider } from "../../provider/Provider.js";

/**
 * FFI library exports (loaded from native or WASM)
 */
export interface StateManagerFFIExports {
	// Lifecycle
	state_manager_create(): bigint | null;
	state_manager_create_with_fork(forkBackend: bigint): bigint | null;
	state_manager_destroy(handle: bigint): void;

	fork_backend_create(
		rpcClientPtr: bigint,
		vtablePtr: bigint,
		blockTag: string,
		maxCacheSize: number,
	): bigint | null;
	fork_backend_destroy(handle: bigint): void;
	fork_backend_clear_cache(handle: bigint): void;
	fork_backend_next_request(
		handle: bigint,
		outRequestId: BigUint64Array,
		outMethod: Uint8Array,
		methodBufLen: number,
		outMethodLen: BigUint64Array,
		outParams: Uint8Array,
		paramsBufLen: number,
		outParamsLen: BigUint64Array,
	): number;
	fork_backend_continue(
		handle: bigint,
		requestId: bigint,
		responsePtr: Uint8Array,
		responseLen: number,
	): number;

	// Sync state operations
	state_manager_get_balance_sync(
		handle: bigint,
		addressHex: string,
		outBuffer: Uint8Array,
		bufferLen: number,
	): number;
	state_manager_set_balance(
		handle: bigint,
		addressHex: string,
		balanceHex: string,
	): number;

	state_manager_get_nonce_sync(
		handle: bigint,
		addressHex: string,
		outNonce: BigUint64Array,
	): number;
	state_manager_set_nonce(
		handle: bigint,
		addressHex: string,
		nonce: bigint,
	): number;

	state_manager_get_storage_sync(
		handle: bigint,
		addressHex: string,
		slotHex: string,
		outBuffer: Uint8Array,
		bufferLen: number,
	): number;
	state_manager_set_storage(
		handle: bigint,
		addressHex: string,
		slotHex: string,
		valueHex: string,
	): number;

	state_manager_get_code_len_sync(
		handle: bigint,
		addressHex: string,
		outLen: BigUint64Array,
	): number;
	state_manager_get_code_sync(
		handle: bigint,
		addressHex: string,
		outBuffer: Uint8Array,
		bufferLen: number,
	): number;
	state_manager_set_code(
		handle: bigint,
		addressHex: string,
		codePtr: Uint8Array,
		codeLen: number,
	): number;

	// Checkpoint operations
	state_manager_checkpoint(handle: bigint): number;
	state_manager_revert(handle: bigint): void;
	state_manager_commit(handle: bigint): void;

	// Snapshot operations
	state_manager_snapshot(handle: bigint, outSnapshotId: BigUint64Array): number;
	state_manager_revert_to_snapshot(handle: bigint, snapshotId: bigint): number;

	// Cache management
	state_manager_clear_caches(handle: bigint): number;
	state_manager_clear_fork_cache(handle: bigint): void;
}

/**
 * Error codes from c_api.zig
 */
export const STATE_MANAGER_SUCCESS = 0;
export const STATE_MANAGER_ERROR_INVALID_INPUT = -1;
export const STATE_MANAGER_ERROR_OUT_OF_MEMORY = -2;
export const STATE_MANAGER_ERROR_INVALID_SNAPSHOT = -3;
export const STATE_MANAGER_ERROR_RPC_FAILED = -4;
export const STATE_MANAGER_ERROR_INVALID_HEX = -5;
export const STATE_MANAGER_ERROR_RPC_PENDING = -6;
export const STATE_MANAGER_ERROR_NO_PENDING_REQUEST = -7;
export const STATE_MANAGER_ERROR_OUTPUT_TOO_SMALL = -8;
export const STATE_MANAGER_ERROR_INVALID_REQUEST = -9;

/**
 * RPC Client interface (must be implemented by adapter)
 */
export interface RpcClient {
	/**
	 * Get account proof (eth_getProof)
	 */
	getProof(
		address: AddressType,
		slots: readonly Hex[],
		blockTag: string,
	): Promise<EthProof>;

	/**
	 * Get contract code (eth_getCode)
	 */
	getCode(address: AddressType, blockTag: string): Promise<Hex>;
}

/**
 * eth_getProof response structure
 */
export interface EthProof {
	nonce: bigint;
	balance: bigint;
	codeHash: Hex;
	storageRoot: Hex;
	storageProof: Array<{
		key: Hex;
		value: Hex;
		proof: Hex[];
	}>;
}

/**
 * StateManager options
 */
export interface StateManagerOptions {
	/**
	 * Optional RPC client for fork mode
	 */
	rpcClient?: RpcClient | Provider;

	/**
	 * Block tag for fork (e.g., "latest", "0x123...")
	 */
	forkBlockTag?: string;

	/**
	 * Max LRU cache size for fork backend
	 */
	maxCacheSize?: number;

	/**
	 * FFI exports (loaded from native-loader)
	 */
	ffi: StateManagerFFIExports;
}

type ForkRequestBuffers = {
	method: Uint8Array;
	params: Uint8Array;
	methodLen: BigUint64Array;
	paramsLen: BigUint64Array;
	requestId: BigUint64Array;
};

type ForkRequest = {
	requestId: bigint;
	method: string;
	params: unknown[];
};

/**
 * Never a valid fork response, so the native side rejects it and drops the
 * pending request.
 */
const REJECTED_RESPONSE = new TextEncoder().encode("false");

/**
 * Key for what a fork request loads: its parameters without the trailing
 * block tag.
 */
const forkTarget = (params: unknown[]): string =>
	JSON.stringify(params).toLowerCase();

/**
 * StateManager TypeScript wrapper
 *
 * Manages Zig StateManager instance and provides async state operations.
 * Tracks pending RPC requests for fork backend continuations.
 *
 * @example
 * ```typescript
 * const manager = new StateManager({
 *   rpcClient: new RpcClientAdapter(httpProvider),
 *   forkBlockTag: '0x112a880',
 *   maxCacheSize: 10000,
 *   ffi: ffiExports
 * });
 *
 * // State operations
 * const balance = await manager.getBalance(address);
 * await manager.setBalance(address, 1000n);
 *
 * // Snapshots
 * const snapId = await manager.snapshot();
 * await manager.setBalance(address, 2000n);
 * await manager.revertToSnapshot(snapId);
 * ```
 */
export class StateManager {
	private readonly nativeHandle: bigint;
	private forkBackendHandle: bigint | null = null;
	private destroyed = false;
	private forkProcessingPromise: Promise<Map<string, unknown>> | null = null;
	private readonly textEncoder = new TextEncoder();
	private readonly textDecoder = new TextDecoder();
	private ffi: StateManagerFFIExports;
	private rpcClient: RpcClient | null = null;
	private rpcProvider: Provider | null = null;
	private forkBlockTag: string;
	private maxCacheSize: number;

	constructor(options: StateManagerOptions) {
		this.ffi = options.ffi;
		this.forkBlockTag = options.forkBlockTag ?? "latest";
		this.maxCacheSize = options.maxCacheSize ?? 10000;

		if (options.rpcClient && "request" in options.rpcClient) {
			this.rpcProvider = options.rpcClient as Provider;
		} else if (options.rpcClient) {
			this.rpcClient = options.rpcClient as RpcClient;
		}

		// Create fork backend if RPC client provided
		if (options.rpcClient) {
			this.forkBackendHandle = this.ffi.fork_backend_create(
				0n, // rpcClientPtr unused (async request/continue handles RPC)
				0n,
				this.encodeCString(this.forkBlockTag) as unknown as string,
				this.maxCacheSize,
			);

			if (!this.forkBackendHandle) {
				throw new Error("Failed to create fork backend");
			}

			// Create StateManager with fork
			const handle = this.ffi.state_manager_create_with_fork(
				this.forkBackendHandle,
			);
			if (!handle) {
				this.ffi.fork_backend_destroy(this.forkBackendHandle);
				throw new Error("Failed to create StateManager with fork");
			}
			this.nativeHandle = handle;
		} else {
			// Create in-memory only StateManager
			const handle = this.ffi.state_manager_create();
			if (!handle) {
				throw new Error("Failed to create StateManager");
			}
			this.nativeHandle = handle;
		}
	}

	/**
	 * Cleanup resources (idempotent; prevents double-free)
	 */
	destroy(): void {
		if (this.destroyed) return;
		this.destroyed = true;
		this.ffi.state_manager_destroy(this.nativeHandle);
		if (this.forkBackendHandle) {
			this.ffi.fork_backend_destroy(this.forkBackendHandle);
			this.forkBackendHandle = null;
		}
	}

	/** Native handle; throws once destroy() has freed it. */
	private get handle(): bigint {
		this.assertActive();
		return this.nativeHandle;
	}

	private assertActive(): void {
		if (this.destroyed) {
			throw new Error("StateManager has been destroyed");
		}
	}

	/**
	 * Encode string as null-terminated buffer for FFI
	 * Workaround for Bun FFI cstring bug in 1.2.20
	 */
	private encodeCString(str: string): Uint8Array {
		this.assertActive();
		return this.textEncoder.encode(`${str}\0`);
	}

	private decodeCString(buffer: Uint8Array): string {
		const nullIndex = buffer.indexOf(0);
		return this.textDecoder.decode(
			nullIndex === -1 ? buffer : buffer.subarray(0, nullIndex),
		);
	}

	/**
	 * Answer every queued request, then throw if the one that loads `target`
	 * failed. Reads share the queue, so a failure belongs only to the reads
	 * waiting on that request.
	 */
	private async resolveForkRequest(target: unknown[]): Promise<void> {
		const failures = await this.processForkRequests();
		const key = forkTarget(target);
		if (failures.has(key)) throw failures.get(key);
	}

	/** Drain the native queue. Returns the errors, keyed by `forkTarget`. */
	private async processForkRequests(): Promise<Map<string, unknown>> {
		const failures = new Map<string, unknown>();
		if (!this.forkBackendHandle || this.destroyed) return failures;
		if (this.forkProcessingPromise) {
			return this.forkProcessingPromise;
		}

		const run = (async () => {
			const buffers = this.createForkRequestBuffers();
			for (let i = 0; i < 1000; i++) {
				this.assertActive();
				const request = this.readForkRequest(this.textDecoder, buffers);
				if (!request) return failures;
				const target = forkTarget(request.params.slice(0, -1));

				let responseBytes: Uint8Array;
				try {
					const response = await this.executeForkRequest(
						request.method,
						request.params,
					);
					responseBytes = this.textEncoder.encode(JSON.stringify(response));
				} catch (error) {
					this.abandonForkRequest(request.requestId);
					failures.set(target, error);
					continue;
				}

				// destroy() may have freed the native handles during the RPC call.
				this.assertActive();
				const forkBackendHandle = this.forkBackendHandle;
				if (!forkBackendHandle) return failures;
				const continueResult = this.ffi.fork_backend_continue(
					forkBackendHandle,
					request.requestId,
					responseBytes,
					responseBytes.length,
				);

				if (continueResult === STATE_MANAGER_SUCCESS) {
					failures.delete(target);
				} else {
					failures.set(
						target,
						new Error(`fork_backend_continue failed: ${continueResult}`),
					);
				}
			}

			throw new Error("Exceeded fork request processing limit");
		})();

		this.forkProcessingPromise = run;
		try {
			return await run;
		} finally {
			if (this.forkProcessingPromise === run) {
				this.forkProcessingPromise = null;
			}
		}
	}

	private createForkRequestBuffers(): ForkRequestBuffers {
		return {
			method: new Uint8Array(64),
			params: new Uint8Array(4096),
			methodLen: new BigUint64Array(1),
			paramsLen: new BigUint64Array(1),
			requestId: new BigUint64Array(1),
		};
	}

	private readForkRequest(
		decoder: TextDecoder,
		buffers: ForkRequestBuffers,
	): ForkRequest | null {
		if (!this.forkBackendHandle) return null;

		let result = this.ffi.fork_backend_next_request(
			this.forkBackendHandle,
			buffers.requestId,
			buffers.method,
			buffers.method.length,
			buffers.methodLen,
			buffers.params,
			buffers.params.length,
			buffers.paramsLen,
		);

		if (result === STATE_MANAGER_ERROR_NO_PENDING_REQUEST) {
			return null;
		}

		if (result === STATE_MANAGER_ERROR_OUTPUT_TOO_SMALL) {
			const neededMethod = Number(buffers.methodLen[0]);
			const neededParams = Number(buffers.paramsLen[0]);
			if (neededMethod > buffers.method.length) {
				buffers.method = new Uint8Array(neededMethod);
			}
			if (neededParams > buffers.params.length) {
				buffers.params = new Uint8Array(neededParams);
			}
			result = this.ffi.fork_backend_next_request(
				this.forkBackendHandle,
				buffers.requestId,
				buffers.method,
				buffers.method.length,
				buffers.methodLen,
				buffers.params,
				buffers.params.length,
				buffers.paramsLen,
			);
		}

		if (result !== STATE_MANAGER_SUCCESS) {
			throw new Error(`fork_backend_next_request failed: ${result}`);
		}

		const method = decoder.decode(
			buffers.method.subarray(0, Number(buffers.methodLen[0])),
		);
		const params = JSON.parse(
			decoder.decode(buffers.params.subarray(0, Number(buffers.paramsLen[0]))),
		) as unknown[];

		return {
			requestId: buffers.requestId[0] ?? 0n,
			method,
			params,
		};
	}

	/**
	 * Write one account field. A fork account has to be loaded first, so the
	 * write is retried once its pending RPC requests are answered.
	 */
	private async writeAccount(
		field: string,
		addressHex: Hex,
		write: () => number,
	): Promise<void> {
		for (let attempt = 0; attempt < 10; attempt++) {
			const result = write();
			if (result === STATE_MANAGER_SUCCESS) return;
			if (result !== STATE_MANAGER_ERROR_RPC_PENDING) {
				throw new Error(`Failed to set ${field}: error ${result}`);
			}
			await this.resolveForkRequest([addressHex, []]);
		}
		throw new Error(`Failed to resolve forked ${field}`);
	}

	/**
	 * Release a request whose RPC call failed. The native side keeps a dequeued
	 * request pending until it is answered, so without this every later read of
	 * the same account would wait on a request that is never sent again.
	 */
	private abandonForkRequest(requestId: bigint): void {
		if (!this.forkBackendHandle) return;
		this.ffi.fork_backend_continue(
			this.forkBackendHandle,
			requestId,
			REJECTED_RESPONSE,
			REJECTED_RESPONSE.length,
		);
	}

	private async executeForkRequest(
		method: string,
		params: unknown[],
	): Promise<unknown> {
		if (this.rpcProvider) {
			return this.rpcProvider.request({ method, params });
		}

		if (!this.rpcClient) {
			throw new Error("Fork RPC client not configured");
		}

		if (method === "eth_getProof") {
			const [addressHex, slots, blockTag] = params as [string, Hex[], string];
			const proof = await this.rpcClient.getProof(
				Address.Address(addressHex) as AddressType,
				slots,
				blockTag,
			);
			return {
				nonce: `0x${proof.nonce.toString(16)}`,
				balance: `0x${proof.balance.toString(16)}`,
				codeHash: proof.codeHash,
				storageHash: proof.storageRoot,
				storageProof: proof.storageProof,
			};
		}

		if (method === "eth_getCode") {
			const [addressHex, blockTag] = params as [string, string];
			return this.rpcClient.getCode(
				Address.Address(addressHex) as AddressType,
				blockTag,
			);
		}

		throw new Error(`Unsupported fork method: ${method}`);
	}

	// ========================================================================
	// State Operations
	// ========================================================================

	/**
	 * Get account balance
	 */
	async getBalance(address: AddressType): Promise<bigint> {
		const addressHex = Address.toHex(address);
		const buffer = new Uint8Array(67); // "0x" + 64 hex + null
		for (let attempt = 0; attempt < 10; attempt++) {
			const result = this.ffi.state_manager_get_balance_sync(
				this.handle,
				this.encodeCString(addressHex) as unknown as string,
				buffer,
				buffer.length,
			);

			if (result === STATE_MANAGER_SUCCESS) {
				return BigInt(this.decodeCString(buffer));
			}

			if (result === STATE_MANAGER_ERROR_RPC_PENDING) {
				await this.resolveForkRequest([addressHex, []]);
				continue;
			}

			throw new Error(`Failed to get balance: error ${result}`);
		}

		throw new Error("Failed to resolve forked balance");
	}

	/**
	 * Set account balance
	 */
	async setBalance(address: AddressType, balance: bigint): Promise<void> {
		const addressHex = Address.toHex(address);
		const balanceHex = `0x${balance.toString(16)}`;

		await this.writeAccount("balance", addressHex, () =>
			this.ffi.state_manager_set_balance(
				this.handle,
				this.encodeCString(addressHex) as unknown as string,
				this.encodeCString(balanceHex) as unknown as string,
			),
		);
	}

	/**
	 * Get account nonce
	 */
	async getNonce(address: AddressType): Promise<bigint> {
		const addressHex = Address.toHex(address);
		const outBuffer = new BigUint64Array(1);
		for (let attempt = 0; attempt < 10; attempt++) {
			const result = this.ffi.state_manager_get_nonce_sync(
				this.handle,
				this.encodeCString(addressHex) as unknown as string,
				outBuffer,
			);

			if (result === STATE_MANAGER_SUCCESS) {
				const nonce = outBuffer[0];
				if (nonce === undefined) {
					throw new Error("Failed to read nonce from buffer");
				}
				return nonce;
			}

			if (result === STATE_MANAGER_ERROR_RPC_PENDING) {
				await this.resolveForkRequest([addressHex, []]);
				continue;
			}

			throw new Error(`Failed to get nonce: error ${result}`);
		}

		throw new Error("Failed to resolve forked nonce");
	}

	/**
	 * Set account nonce
	 */
	async setNonce(address: AddressType, nonce: bigint): Promise<void> {
		const addressHex = Address.toHex(address);

		await this.writeAccount("nonce", addressHex, () =>
			this.ffi.state_manager_set_nonce(
				this.handle,
				this.encodeCString(addressHex) as unknown as string,
				nonce,
			),
		);
	}

	/**
	 * Get storage slot value
	 */
	async getStorage(address: AddressType, slot: Hex): Promise<Hex> {
		const addressHex = Address.toHex(address);
		const buffer = new Uint8Array(67);
		for (let attempt = 0; attempt < 10; attempt++) {
			const result = this.ffi.state_manager_get_storage_sync(
				this.handle,
				this.encodeCString(addressHex) as unknown as string,
				this.encodeCString(slot) as unknown as string,
				buffer,
				buffer.length,
			);

			if (result === STATE_MANAGER_SUCCESS) {
				return this.decodeCString(buffer) as Hex;
			}

			if (result === STATE_MANAGER_ERROR_RPC_PENDING) {
				// The native side sends the slot as 32 bytes.
				const slotKey = `0x${BigInt(slot).toString(16).padStart(64, "0")}`;
				await this.resolveForkRequest([addressHex, [slotKey]]);
				continue;
			}

			throw new Error(`Failed to get storage: error ${result}`);
		}

		throw new Error("Failed to resolve forked storage");
	}

	/**
	 * Set storage slot value
	 */
	async setStorage(address: AddressType, slot: Hex, value: Hex): Promise<void> {
		const addressHex = Address.toHex(address);

		const result = this.ffi.state_manager_set_storage(
			this.handle,
			this.encodeCString(addressHex) as unknown as string,
			this.encodeCString(slot) as unknown as string,
			this.encodeCString(value) as unknown as string,
		);

		if (result !== STATE_MANAGER_SUCCESS) {
			throw new Error(`Failed to set storage: error ${result}`);
		}
	}

	/**
	 * Get contract code
	 */
	async getCode(address: AddressType): Promise<Hex> {
		const addressHex = Address.toHex(address);
		for (let attempt = 0; attempt < 10; attempt++) {
			// Get code length first
			const lenBuffer = new BigUint64Array(1);
			const lenResult = this.ffi.state_manager_get_code_len_sync(
				this.handle,
				this.encodeCString(addressHex) as unknown as string,
				lenBuffer,
			);

			if (lenResult === STATE_MANAGER_ERROR_RPC_PENDING) {
				await this.resolveForkRequest([addressHex]);
				continue;
			}

			if (lenResult !== STATE_MANAGER_SUCCESS) {
				throw new Error(`Failed to get code length: error ${lenResult}`);
			}

			const codeLen = Number(lenBuffer[0]);
			if (codeLen === 0) {
				return "0x" as Hex;
			}

			// Get code bytes
			const codeBuffer = new Uint8Array(codeLen);
			const codeResult = this.ffi.state_manager_get_code_sync(
				this.handle,
				this.encodeCString(addressHex) as unknown as string,
				codeBuffer,
				codeLen,
			);

			if (codeResult === STATE_MANAGER_ERROR_RPC_PENDING) {
				await this.resolveForkRequest([addressHex]);
				continue;
			}

			if (codeResult !== STATE_MANAGER_SUCCESS) {
				throw new Error(`Failed to get code: error ${codeResult}`);
			}

			return HexUtils.fromBytes(codeBuffer);
		}

		throw new Error("Failed to resolve forked code");
	}

	/**
	 * Set contract code
	 */
	async setCode(address: AddressType, code: Hex): Promise<void> {
		const addressHex = Address.toHex(address);
		const codeBytes = HexUtils.toBytes(code);

		const result = this.ffi.state_manager_set_code(
			this.handle,
			this.encodeCString(addressHex) as unknown as string,
			codeBytes,
			codeBytes.length,
		);

		if (result !== STATE_MANAGER_SUCCESS) {
			throw new Error(`Failed to set code: error ${result}`);
		}
	}

	// ========================================================================
	// Checkpoint Operations
	// ========================================================================

	/**
	 * Create checkpoint (can be reverted or committed)
	 */
	async checkpoint(): Promise<void> {
		const result = this.ffi.state_manager_checkpoint(this.handle);
		if (result !== STATE_MANAGER_SUCCESS) {
			throw new Error(`Failed to checkpoint: error ${result}`);
		}
	}

	/**
	 * Revert to last checkpoint
	 */
	revert(): void {
		this.ffi.state_manager_revert(this.handle);
	}

	/**
	 * Commit last checkpoint (merge into parent)
	 */
	commit(): void {
		this.ffi.state_manager_commit(this.handle);
	}

	// ========================================================================
	// Snapshot Operations (for tevm_snapshot/tevm_revert)
	// ========================================================================

	/**
	 * Create snapshot and return snapshot ID
	 */
	async snapshot(): Promise<bigint> {
		const outBuffer = new BigUint64Array(1);
		const result = this.ffi.state_manager_snapshot(this.handle, outBuffer);

		if (result !== STATE_MANAGER_SUCCESS) {
			throw new Error(`Failed to snapshot: error ${result}`);
		}

		const snapshotId = outBuffer[0];
		if (snapshotId === undefined) {
			throw new Error("Failed to read snapshot ID from buffer");
		}
		return snapshotId;
	}

	/**
	 * Revert to snapshot ID
	 */
	async revertToSnapshot(snapshotId: bigint): Promise<void> {
		const result = this.ffi.state_manager_revert_to_snapshot(
			this.handle,
			snapshotId,
		);

		if (result !== STATE_MANAGER_SUCCESS) {
			if (result === STATE_MANAGER_ERROR_INVALID_SNAPSHOT) {
				throw new Error(`Invalid snapshot ID: ${snapshotId}`);
			}
			throw new Error(`Failed to revert to snapshot: error ${result}`);
		}
	}

	// ========================================================================
	// Cache Management
	// ========================================================================

	/**
	 * Clear all caches (normal + fork)
	 *
	 * @throws {Error} If an open checkpoint needs memory that cannot be allocated. The caches are unchanged.
	 */
	clearCaches(): void {
		const result = this.ffi.state_manager_clear_caches(this.handle);
		// Bindings built before this call returned a status yield `undefined`.
		if (result < STATE_MANAGER_SUCCESS) {
			throw new Error(`Failed to clear caches: error ${result}`);
		}
	}

	/**
	 * Clear only fork cache
	 */
	clearForkCache(): void {
		this.ffi.state_manager_clear_fork_cache(this.handle);
	}
}
