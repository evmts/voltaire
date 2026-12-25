/**
 * Fork Provider
 *
 * Provider implementation that forks from an upstream RPC node at a specific block.
 * Uses StateManager + Blockchain FFI for state and block operations.
 *
 * @module provider/ForkProvider
 */

import type {
	Block,
	BlockchainFFIExports,
} from "../blockchain/Blockchain/index.js";
import { Blockchain } from "../blockchain/Blockchain/index.js";
import {
	isBun,
	isNode,
	loadForkWasm,
	loadNative,
} from "../native-loader/index.js";
import type { AddressType } from "../primitives/Address/AddressType.js";
import { Address } from "../primitives/Address/index.js";
import type { Hex } from "../primitives/Hex/HexType.js";
import * as HexUtils from "../primitives/Hex/index.js";
import type { StateManagerFFIExports } from "../state-manager/StateManager/index.js";
import { StateManager } from "../state-manager/StateManager/index.js";
import { ProviderRpcError } from "./events/ProviderRpcError.js";
import type { ForkProviderOptions } from "./ForkProviderOptions.js";
import { HttpProvider } from "./HttpProvider.js";
import type { Provider } from "./Provider.js";
import {
	type ProviderEvent,
	type ProviderEventListener,
	type ProviderEventMap,
	ProviderRpcErrorCode,
	type RequestArguments,
} from "./types.js";

/** Tags that mean "the head of the fork" instead of the live upstream head. */
const HEAD_TAGS: ReadonlySet<unknown> = new Set([
	undefined,
	null,
	"latest",
	"pending",
	"safe",
	"finalized",
]);

/** Position of the block parameter in methods that are answered upstream. */
const BLOCK_PARAM_INDEX: ReadonlyMap<string, number> = new Map([
	["eth_call", 1],
	["eth_estimateGas", 1],
	["eth_createAccessList", 1],
	["eth_simulateV1", 1],
	["eth_feeHistory", 1],
	["eth_getProof", 2],
	["eth_getBlockReceipts", 0],
	["eth_getBlockTransactionCountByNumber", 0],
	["eth_getTransactionByBlockNumberAndIndex", 0],
	["eth_getUncleByBlockNumberAndIndex", 0],
	["eth_getUncleCountByBlockNumber", 0],
	["debug_traceCall", 1],
]);

/**
 * Fork Provider implementation
 *
 * Provides EIP-1193 interface backed by StateManager + Blockchain FFI.
 * Forks from upstream RPC at specific block, stores new state locally.
 *
 * ## Features
 *
 * - **Fork from mainnet** - Clone state at any block from upstream RPC
 * - **State caching** - LRU cache for remote state (balance, storage, code)
 * - **Block caching** - Cache fork blocks in memory
 * - **Local execution** - Execute transactions on forked state
 * - **Checkpoints/snapshots** - State rollback capabilities
 *
 * @example
 * ```typescript
 * const provider = new ForkProvider({
 *   fork: {
 *     forkUrl: 'https://eth.llamarpc.com',
 *     forkBlockNumber: 18000000n,
 *     maxCacheSize: 10000
 *   },
 *   chainId: 1
 * });
 *
 * // Read fork state
 * const balance = await provider.request({
 *   method: 'eth_getBalance',
 *   params: ['0x123...', 'latest']
 * });
 *
 * // Get blocks
 * const block = await provider.request({
 *   method: 'eth_getBlockByNumber',
 *   params: ['0x112a880', false]
 * });
 * ```
 */
export class ForkProvider implements Provider {
	// Configuration
	private chainId: number;
	private forkBlockNumber: bigint;
	private forkBlockHash?: string;

	// FFI layer
	private stateManager!: StateManager;
	private blockchain!: Blockchain;

	// RPC client for upstream
	private rpcClient: Provider;

	// FFI initialization state
	private _ffiOptions: ForkProviderOptions | null = null;
	private _ffiInitialized = false;
	private _ffiLoadPromise: Promise<void> | null = null;

	// Event listeners
	private eventListeners: Map<ProviderEvent, Set<ProviderEventListener>> =
		new Map();

	constructor(options: ForkProviderOptions) {
		this.chainId = options.chainId ?? 1;
		this.forkBlockNumber = options.fork.forkBlockNumber;
		this.forkBlockHash = options.fork.forkBlockHash;

		// Create or use provided RPC client
		this.rpcClient =
			options.rpcClient ?? new HttpProvider(options.fork.forkUrl);

		// Initialize FFI layers
		// NOTE: This requires FFI exports to be loaded
		// Production code should pass these through options
		this.initializeFFI(options);
	}

	/**
	 * Initialize StateManager + Blockchain FFI layers
	 * Stores options for lazy loading (FFI loaded on first request)
	 */
	private initializeFFI(options: ForkProviderOptions): void {
		// Store options for lazy loading
		// FFI will be loaded on first request() call
		this._ffiOptions = options;
		this._ffiInitialized = false;
	}

	/**
	 * Ensure FFI is loaded (lazy initialization, deduplicated across concurrent requests).
	 */
	private async ensureFFILoaded(): Promise<void> {
		if (this._ffiInitialized) return;
		if (this._ffiLoadPromise) return this._ffiLoadPromise;

		this._ffiLoadPromise = this.loadFFIOnce().finally(() => {
			if (!this._ffiInitialized) {
				this._ffiLoadPromise = null;
			}
		});
		return this._ffiLoadPromise;
	}

	private async loadFFIOnce(): Promise<void> {
		if (!this._ffiOptions) {
			throw new Error("ForkProvider options not initialized");
		}

		let stateManagerFFI: StateManagerFFIExports;
		let blockchainFFI: BlockchainFFIExports;

		if (this._ffiOptions.ffi) {
			stateManagerFFI = this._ffiOptions.ffi.stateManager;
			blockchainFFI = this._ffiOptions.ffi.blockchain;
		} else {
			const useWasm = this._ffiOptions.useWasm ?? (!isBun() && !isNode());
			if (useWasm) {
				const wasm = await loadForkWasm(this._ffiOptions.wasm);
				stateManagerFFI = wasm.stateManager;
				blockchainFFI = wasm.blockchain;
			} else {
				const native = await loadNative();
				stateManagerFFI = native as unknown as StateManagerFFIExports;
				blockchainFFI = native as unknown as BlockchainFFIExports;
			}
		}

		this.stateManager = new StateManager({
			rpcClient: this.rpcClient,
			forkBlockTag: `0x${this.forkBlockNumber.toString(16)}`,
			maxCacheSize: this._ffiOptions.fork.maxCacheSize ?? 10000,
			ffi: stateManagerFFI,
		});

		this.blockchain = new Blockchain({
			rpcClient: this.rpcClient,
			forkBlockNumber: this.forkBlockNumber,
			ffi: blockchainFFI,
		});

		this._ffiInitialized = true;
	}

	private async handleBlockRpc(method: string, p: unknown[]): Promise<unknown> {
		if (method === "eth_blockNumber") {
			const headNumber = await this.blockchain.getHeadBlockNumber();
			return `0x${(headNumber ?? this.forkBlockNumber).toString(16)}`;
		}
		// Blocks up to the fork point are immutable and come from upstream as they
		// are. The FFI block cache keeps header fields only, so it cannot supply
		// transactions, uncles or withdrawals.
		const fullTx = (p[1] as boolean | undefined) ?? false;
		if (method === "eth_getBlockByNumber") {
			const number = this.resolveBlockTag(p[0] as string);
			if (number <= this.forkBlockNumber) {
				return this.rpcClient.request({
					method,
					params: [`0x${number.toString(16)}`, fullTx],
				});
			}
			const local = await this.blockchain.getBlockByNumber(number);
			return local ? this.formatBlock(local, fullTx) : null;
		}

		const hash = p[0] as Hex;
		if (this.blockchain.hasBlock(hash)) {
			const local = await this.blockchain.getBlockByHash(hash);
			if (local && local.number > this.forkBlockNumber) {
				return this.formatBlock(local, fullTx);
			}
		}
		const block = (await this.rpcClient.request({
			method,
			params: [hash, fullTx],
		})) as { number?: string | null } | null;
		if (block?.number && BigInt(block.number) > this.forkBlockNumber) {
			return null;
		}
		return block;
	}

	private async handleStateRpc(method: string, p: unknown[]): Promise<unknown> {
		const address = Address(p[0] as string) as AddressType;
		const blockTag = method === "eth_getStorageAt" ? p[2] : p[1];
		if (this.isBeforeFork(blockTag)) {
			return this.rpcClient.request({ method, params: p });
		}
		switch (method) {
			case "eth_getBalance": {
				const balance = await this.stateManager.getBalance(address);
				return `0x${balance.toString(16)}`;
			}
			case "eth_getTransactionCount": {
				const nonce = await this.stateManager.getNonce(address);
				return `0x${nonce.toString(16)}`;
			}
			case "eth_getCode":
				return this.stateManager.getCode(address);
			default:
				return this.stateManager.getStorage(address, p[1] as Hex);
		}
	}

	private async handleAnvilRpc(method: string, p: unknown[]): Promise<unknown> {
		if (method === "evm_snapshot") {
			const snapshotId = await this.stateManager.snapshot();
			return `0x${snapshotId.toString(16)}`;
		}
		if (method === "evm_revert") {
			await this.stateManager.revertToSnapshot(BigInt(p[0] as string));
			return true;
		}
		const address = Address((p[0] as string).toLowerCase()) as AddressType;
		switch (method) {
			case "anvil_setBalance":
			case "hardhat_setBalance":
				await this.stateManager.setBalance(address, BigInt(p[1] as string));
				return true;
			case "anvil_setCode":
			case "hardhat_setCode": {
				const code = HexUtils.toBytes(p[1] as `0x${string}`);
				await this.stateManager.setCode(address, HexUtils.fromBytes(code));
				return true;
			}
			case "anvil_setNonce":
			case "hardhat_setNonce":
				await this.stateManager.setNonce(address, BigInt(p[1] as string));
				return true;
			default: {
				const slot = BigInt(p[1] as string);
				const value = BigInt(p[2] as string);
				await this.stateManager.setStorage(
					address,
					`0x${slot.toString(16)}` as Hex,
					`0x${value.toString(16)}` as Hex,
				);
				return true;
			}
		}
	}

	/**
	 * EIP-1193 request method
	 */
	async request(args: RequestArguments): Promise<unknown> {
		await this.ensureFFILoaded();
		const { method, params = [] } = args;
		const p = Array.isArray(params) ? params : [params];

		switch (method) {
			case "net_version":
				return String(this.chainId);
			case "eth_chainId":
				return `0x${this.chainId.toString(16)}`;
			case "eth_syncing":
				return false;
			case "web3_clientVersion":
				return "Voltaire/ForkProvider/1.0.0";
			case "eth_accounts":
				return [];
			case "eth_coinbase":
				return "0x0000000000000000000000000000000000000000";

			case "eth_blockNumber":
			case "eth_getBlockByNumber":
			case "eth_getBlockByHash":
				return this.handleBlockRpc(method, p);

			case "eth_getBalance":
			case "eth_getTransactionCount":
			case "eth_getCode":
			case "eth_getStorageAt":
				return this.handleStateRpc(method, p);

			case "anvil_setBalance":
			case "hardhat_setBalance":
			case "anvil_setCode":
			case "hardhat_setCode":
			case "anvil_setNonce":
			case "hardhat_setNonce":
			case "anvil_setStorageAt":
			case "hardhat_setStorageAt":
			case "evm_snapshot":
			case "evm_revert":
				return this.handleAnvilRpc(method, p);

			case "eth_sendTransaction":
			case "eth_sendRawTransaction":
				throw new ProviderRpcError(
					ProviderRpcErrorCode.UnsupportedMethod,
					`${method} not supported in ForkProvider`,
				);

			case "eth_sign":
			case "eth_signTransaction":
			case "eth_signTypedData":
			case "eth_signTypedData_v4":
				throw new ProviderRpcError(
					ProviderRpcErrorCode.UnsupportedMethod,
					"Signing not supported in ForkProvider",
				);

			default:
				if (method.startsWith("engine_")) {
					throw new ProviderRpcError(
						ProviderRpcErrorCode.UnsupportedMethod,
						"Engine API not supported",
					);
				}
				return this.rpcClient.request(this.pinToFork(args, p));
		}
	}

	/**
	 * Check if a block parameter selects state older than the fork point.
	 * Local state only covers the fork block, so upstream answers these.
	 */
	private isBeforeFork(tag: unknown): boolean {
		if (HEAD_TAGS.has(tag)) return false;
		if (tag === "earliest") return this.forkBlockNumber > 0n;
		if (typeof tag === "string") {
			return /^0x[0-9a-f]+$/i.test(tag) && BigInt(tag) < this.forkBlockNumber;
		}
		// EIP-1898 block identifiers
		const { blockNumber, blockHash } = tag as {
			blockNumber?: unknown;
			blockHash?: string;
		};
		if (blockHash !== undefined) return blockHash !== this.forkBlockHash;
		return this.isBeforeFork(blockNumber);
	}

	/**
	 * Replace head tags with the fork block in requests that upstream answers.
	 * Upstream would otherwise resolve them against the live chain.
	 */
	private pinToFork(args: RequestArguments, p: unknown[]): RequestArguments {
		const forkBlock = `0x${this.forkBlockNumber.toString(16)}`;
		const pin = (tag: unknown) => (HEAD_TAGS.has(tag) ? forkBlock : tag);

		if (args.method === "eth_getLogs") {
			const filter = p[0] as Record<string, unknown> | undefined;
			if (!filter || filter.blockHash !== undefined) return args;
			return {
				...args,
				params: [
					{
						...filter,
						fromBlock: pin(filter.fromBlock),
						toBlock: pin(filter.toBlock),
					},
					...p.slice(1),
				],
			};
		}

		const index = BLOCK_PARAM_INDEX.get(args.method);
		if (index === undefined || p.length < index) return args;
		return {
			...args,
			params: [...p.slice(0, index), pin(p[index]), ...p.slice(index + 1)],
		};
	}

	/**
	 * Resolve block tag to block number
	 */
	private resolveBlockTag(tag: string): bigint {
		if (
			tag === "latest" ||
			tag === "pending" ||
			tag === "safe" ||
			tag === "finalized"
		) {
			// Use fork block as head for now
			// Production should track current head
			return this.forkBlockNumber;
		}
		if (tag === "earliest") {
			return 0n;
		}
		return BigInt(tag);
	}

	/**
	 * Format block for JSON-RPC response
	 */
	private formatBlock(
		block: Block,
		_fullTransactions = false,
	): Record<string, unknown> {
		// Simplified formatting - production should handle full block structure
		return {
			number: `0x${block.number.toString(16)}`,
			hash: block.hash,
			parentHash: block.parentHash,
			timestamp: `0x${block.timestamp.toString(16)}`,
			gasLimit: `0x${block.gasLimit.toString(16)}`,
			gasUsed: `0x${block.gasUsed.toString(16)}`,
			baseFeePerGas:
				block.baseFeePerGas !== undefined
					? `0x${block.baseFeePerGas.toString(16)}`
					: undefined,
			miner: block.beneficiary,
			difficulty: `0x${block.difficulty.toString(16)}`,
			totalDifficulty:
				block.totalDifficulty !== undefined
					? `0x${block.totalDifficulty.toString(16)}`
					: "0x0",
			extraData: block.extraData,
			size: `0x${block.size.toString(16)}`,
			nonce: `0x${block.nonce.toString(16).padStart(16, "0")}`,
			mixHash: block.mixHash,
			sha3Uncles: block.ommersHash,
			logsBloom: block.logsBloom,
			transactionsRoot: block.transactionsRoot,
			stateRoot: block.stateRoot,
			receiptsRoot: block.receiptsRoot,
			transactions: [],
			uncles: [],
			withdrawals: block.withdrawals,
			withdrawalsRoot: block.withdrawalsRoot,
			blobGasUsed:
				block.blobGasUsed !== undefined
					? `0x${block.blobGasUsed.toString(16)}`
					: undefined,
			excessBlobGas:
				block.excessBlobGas !== undefined
					? `0x${block.excessBlobGas.toString(16)}`
					: undefined,
			parentBeaconBlockRoot: block.parentBeaconBlockRoot,
		};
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
	 * Cleanup resources
	 */
	destroy(): void {
		this.eventListeners.clear();
		if (this.stateManager) {
			this.stateManager.destroy();
		}
		if (this.blockchain) {
			this.blockchain.destroy();
		}
	}
}
