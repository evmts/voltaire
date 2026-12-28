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
import { JsonRpcErrorCode } from "../jsonrpc/types.js";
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
	["eth_getBlockTransactionCountByHash", 0],
	["eth_getTransactionByBlockNumberAndIndex", 0],
	["eth_getUncleByBlockNumberAndIndex", 0],
	["eth_getUncleByBlockHashAndIndex", 0],
	["eth_getUncleCountByBlockNumber", 0],
	["eth_getUncleCountByBlockHash", 0],
	["eth_getRawTransactionByBlockNumberAndIndex", 0],
	["eth_getRawTransactionByBlockHashAndIndex", 0],
	["debug_traceCall", 1],
	["debug_traceBlockByNumber", 0],
	["debug_traceBlockByHash", 0],
	["debug_getRawBlock", 0],
	["debug_getRawHeader", 0],
	["debug_getRawReceipts", 0],
]);

/** Upstream lookups that answer null for transactions the fork does not have. */
const TRANSACTION_LOOKUPS: ReadonlySet<string> = new Set([
	"eth_getTransactionByHash",
	"eth_getTransactionReceipt",
	"eth_getTransactionByBlockHashAndIndex",
]);

/** Upstream answers about a transaction that do not name its block. */
const TRANSACTION_DETAILS: ReadonlySet<string> = new Set([
	"eth_getRawTransactionByHash",
	"debug_getRawTransaction",
	"debug_traceTransaction",
]);

/** Upstream execution that takes state overrides as its third parameter. */
const STATE_OVERRIDE_METHODS: ReadonlySet<string> = new Set([
	"eth_call",
	"eth_estimateGas",
	"eth_createAccessList",
]);

/** Name the head of the fork, directly or in an EIP-1898 object. */
function isHeadTag(tag: unknown): boolean {
	if (HEAD_TAGS.has(tag)) return true;
	if (typeof tag !== "object" || tag === null) return false;
	const { blockNumber, blockHash } = tag as Record<string, unknown>;
	return HEAD_TAGS.has(blockHash ?? blockNumber);
}

/**
 * Where a requested block lies: at the head of the fork, in the history that
 * upstream answers, or after the fork point, where the fork has no block.
 */
type BlockPosition = "fork" | "history" | "missing";

/** State override of one account, as accepted by `eth_call`. */
interface AccountOverride {
	balance?: string;
	nonce?: string;
	code?: string;
	state?: Record<string, string>;
	stateDiff?: Record<string, string>;
}

type StateOverrides = Record<string, AccountOverride>;

/** Parts of an account changed through `anvil_*` and `hardhat_*` methods. */
interface LocalWrites {
	address: AddressType;
	balance?: boolean;
	nonce?: boolean;
	code?: boolean;
	slots: Set<Hex>;
}

function toWord(quantity: string): string {
	return `0x${BigInt(quantity).toString(16).padStart(64, "0")}`;
}

/** Combine local writes with the overrides of the caller, which win. */
function mergeStateOverrides(
	local: StateOverrides,
	requested: StateOverrides | null | undefined,
): StateOverrides {
	const merged = { ...local };
	for (const [address, override] of Object.entries(requested ?? {})) {
		const key = address.toLowerCase();
		const { stateDiff, ...account } = merged[key] ?? {};
		merged[key] = { ...account, ...override };
		// `state` replaces the whole storage and excludes `stateDiff`.
		if (stateDiff && override.state === undefined) {
			merged[key].stateDiff = { ...stateDiff, ...override.stateDiff };
		}
	}
	return merged;
}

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
 * - **Local writes** - Set balance, nonce, code and storage with `anvil_*` methods
 * - **Checkpoints/snapshots** - State rollback capabilities
 *
 * ## Execution
 *
 * The provider has no local EVM. Upstream executes `eth_call`,
 * `eth_estimateGas` and `eth_createAccessList` at the fork block and receives
 * local writes as state overrides, which it has to support. `eth_getProof`,
 * `eth_simulateV1` and `debug_traceCall` do not see local writes.
 * `eth_sendTransaction` and `eth_sendRawTransaction` are not supported.
 *
 * The chain ends at the fork block. Reads at a later block fail with
 * "Block not found", and lookups of later blocks or transactions return null.
 * Subscriptions, block filters and other `debug_*` and `trace_*` methods are
 * rejected because upstream would answer them from the live chain. Fee
 * suggestions such as `eth_gasPrice` and node status still describe upstream.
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

	// Local writes by lowercase address. Values stay in the state manager, so
	// snapshots and reverts apply to them.
	private localWrites: Map<string, LocalWrites> = new Map();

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
		const position = await this.locateBlock(blockTag);
		if (position === "missing") throw this.blockNotFound(blockTag);
		if (position === "history") {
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
				this.writesTo(address).balance = true;
				return true;
			case "anvil_setCode":
			case "hardhat_setCode": {
				const code = HexUtils.toBytes(p[1] as `0x${string}`);
				await this.stateManager.setCode(address, HexUtils.fromBytes(code));
				this.writesTo(address).code = true;
				return true;
			}
			case "anvil_setNonce":
			case "hardhat_setNonce":
				await this.stateManager.setNonce(address, BigInt(p[1] as string));
				this.writesTo(address).nonce = true;
				return true;
			default: {
				const slot = `0x${BigInt(p[1] as string).toString(16)}` as Hex;
				const value = BigInt(p[2] as string);
				await this.stateManager.setStorage(
					address,
					slot,
					`0x${value.toString(16)}` as Hex,
				);
				this.writesTo(address).slots.add(slot);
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

			case "eth_newBlockFilter":
			case "eth_newPendingTransactionFilter":
			case "eth_subscribe":
				throw new ProviderRpcError(
					ProviderRpcErrorCode.UnsupportedMethod,
					`${method} would follow the live chain instead of the fork`,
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
				return this.requestUpstream(args, p);
		}
	}

	/** Check for a block number, as a hex quantity, after the fork point. */
	private isAfterFork(quantity: unknown): boolean {
		return (
			typeof quantity === "string" &&
			/^0x[0-9a-f]+$/i.test(quantity) &&
			BigInt(quantity) > this.forkBlockNumber
		);
	}

	private blockNotFound(tag: unknown): ProviderRpcError {
		const block = typeof tag === "string" ? tag : JSON.stringify(tag);
		return new ProviderRpcError(
			JsonRpcErrorCode.INVALID_INPUT,
			`Block not found: ${block}`,
		);
	}

	/**
	 * Locate a block parameter: a tag, number, hash or EIP-1898 identifier.
	 * Malformed values count as history, so that upstream rejects them.
	 */
	private async locateBlock(tag: unknown): Promise<BlockPosition> {
		if (HEAD_TAGS.has(tag)) return "fork";
		if (typeof tag === "object") {
			const { blockNumber, blockHash } = tag as Record<string, unknown>;
			return this.locateBlock(blockHash ?? blockNumber);
		}
		if (typeof tag !== "string") return "history";
		if (tag.length === 66) return this.locateBlockHash(tag);
		if (this.isAfterFork(tag)) return "missing";
		const number = tag === "earliest" ? "0x0" : tag;
		return /^0x[0-9a-f]+$/i.test(number) &&
			BigInt(number) === this.forkBlockNumber
			? "fork"
			: "history";
	}

	private async locateBlockHash(hash: string): Promise<BlockPosition> {
		const forkHash = this.forkBlockHash?.toLowerCase();
		if (hash.toLowerCase() === forkHash) return "fork";
		const block = (await this.rpcClient.request({
			method: "eth_getBlockByHash",
			params: [hash, false],
		})) as { number?: string | null } | null;
		if (!block?.number) return "history";
		if (this.isAfterFork(block.number)) return "missing";
		if (
			forkHash !== undefined ||
			BigInt(block.number) !== this.forkBlockNumber
		) {
			return "history";
		}
		// A sibling at the fork height must not see local writes.
		const canonical = (await this.rpcClient.request({
			method: "eth_getBlockByNumber",
			params: [`0x${this.forkBlockNumber.toString(16)}`, false],
		})) as { hash?: string | null } | null;
		return canonical?.hash?.toLowerCase() === hash.toLowerCase()
			? "fork"
			: "history";
	}

	/**
	 * Send a request upstream as if the chain ended at the fork block.
	 * Upstream would otherwise resolve blocks against the live chain.
	 */
	private async requestUpstream(
		args: RequestArguments,
		p: unknown[],
	): Promise<unknown> {
		const { method } = args;
		if (method === "eth_getLogs" || method === "eth_newFilter") {
			return this.requestLogs(args, p);
		}
		if (TRANSACTION_LOOKUPS.has(method)) return this.lookUpTransaction(args);
		if (TRANSACTION_DETAILS.has(method)) {
			return this.requestTransactionDetails(args, p[0]);
		}

		const index = BLOCK_PARAM_INDEX.get(method);
		if (index === undefined && /^(debug|trace)_/.test(method)) {
			throw new ProviderRpcError(
				ProviderRpcErrorCode.UnsupportedMethod,
				`${method} would read the live chain instead of the fork`,
			);
		}
		if (index === undefined || p.length < index) {
			return this.rpcClient.request(args);
		}
		const tag = p[index];
		const position = await this.locateBlock(tag);
		if (position === "missing") {
			// Methods that look up a block answer null when it does not exist.
			if (index === 0 && !method.startsWith("debug_")) return null;
			throw this.blockNotFound(tag);
		}
		const params = [...p];
		if (isHeadTag(tag)) {
			params[index] = `0x${this.forkBlockNumber.toString(16)}`;
		}
		if (
			position === "fork" &&
			this.localWrites.size > 0 &&
			STATE_OVERRIDE_METHODS.has(method)
		) {
			params[2] = mergeStateOverrides(
				await this.readLocalWrites(),
				p[2] as StateOverrides | null | undefined,
			);
		}
		return this.rpcClient.request({ ...args, params });
	}

	/** Look up a transaction or receipt that the fork has, or answer null. */
	private async lookUpTransaction(args: RequestArguments): Promise<unknown> {
		const found = (await this.rpcClient.request(args)) as {
			blockNumber?: unknown;
		} | null;
		// A null block number marks a transaction pending on the live chain.
		return found?.blockNumber === null || this.isAfterFork(found?.blockNumber)
			? null
			: found;
	}

	/** Ask upstream about a transaction only if the fork has it. */
	private async requestTransactionDetails(
		args: RequestArguments,
		hash: unknown,
	): Promise<unknown> {
		const lookup = { method: "eth_getTransactionByHash", params: [hash] };
		if (await this.lookUpTransaction(lookup)) {
			return this.rpcClient.request(args);
		}
		if (args.method !== "debug_traceTransaction") return null;
		throw new ProviderRpcError(
			JsonRpcErrorCode.INVALID_INPUT,
			`Transaction not found: ${hash}`,
		);
	}

	private async requestLogs(
		args: RequestArguments,
		p: unknown[],
	): Promise<unknown> {
		const { blockHash, ...filter } = (p[0] ?? {}) as Record<string, unknown>;
		if (blockHash !== undefined && blockHash !== null) {
			// Upstream returns only an ID, so later blocks could not be hidden.
			if (args.method === "eth_newFilter") {
				throw new ProviderRpcError(
					ProviderRpcErrorCode.UnsupportedMethod,
					"eth_newFilter with a blockHash is not supported. Use eth_getLogs.",
				);
			}
			const logs = await this.rpcClient.request(args);
			if (Array.isArray(logs) && this.isAfterFork(logs[0]?.blockNumber)) {
				throw this.blockNotFound(blockHash);
			}
			return logs;
		}
		if (this.isAfterFork(filter.fromBlock)) {
			// A filter needs an ID from upstream, which has blocks in this range.
			if (args.method === "eth_newFilter") {
				throw this.blockNotFound(filter.fromBlock);
			}
			return [];
		}
		const clamp = (tag: unknown) =>
			HEAD_TAGS.has(tag) || this.isAfterFork(tag)
				? `0x${this.forkBlockNumber.toString(16)}`
				: tag;
		const range = {
			fromBlock: clamp(filter.fromBlock),
			toBlock: clamp(filter.toBlock),
		};
		return this.rpcClient.request({
			...args,
			params: [{ ...filter, ...range }, ...p.slice(1)],
		});
	}

	private writesTo(address: AddressType): LocalWrites {
		const key = HexUtils.fromBytes(address);
		let writes = this.localWrites.get(key);
		if (!writes) {
			writes = { address, slots: new Set() };
			this.localWrites.set(key, writes);
		}
		return writes;
	}

	/** Read the current values of local writes as state overrides. */
	private async readLocalWrites(): Promise<StateOverrides> {
		const overrides: StateOverrides = {};
		for (const [key, { address, ...writes }] of this.localWrites) {
			const override: AccountOverride = {};
			if (writes.balance) {
				const balance = await this.stateManager.getBalance(address);
				override.balance = `0x${balance.toString(16)}`;
			}
			if (writes.nonce) {
				const nonce = await this.stateManager.getNonce(address);
				override.nonce = `0x${nonce.toString(16)}`;
			}
			if (writes.code) override.code = await this.stateManager.getCode(address);
			for (const slot of writes.slots) {
				const value = await this.stateManager.getStorage(address, slot);
				override.stateDiff = {
					...override.stateDiff,
					[toWord(slot)]: toWord(value),
				};
			}
			overrides[key] = override;
		}
		return overrides;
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
