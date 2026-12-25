/**
 * In-Memory Provider
 *
 * Provider implementation that keeps accounts, blocks and receipts in memory for
 * testing and development. It applies value transfers and does not execute bytecode.
 *
 * @module provider/InMemoryProvider
 */

import { hash as keccak256 } from "../crypto/Keccak256/hash.js";
import { Frame } from "../evm/Frame/index.js";
import { JsonRpcErrorCode } from "../jsonrpc/types.js";
import type { AddressType } from "../primitives/Address/AddressType.js";
import { Address } from "../primitives/Address/index.js";
import * as Hex from "../primitives/Hex/index.js";
import { encode as rlpEncode } from "../primitives/Rlp/encode.js";
import { ProviderRpcError } from "./events/ProviderRpcError.js";
import type { Provider } from "./Provider.js";
import {
	type ProviderEvent,
	type ProviderEventListener,
	type ProviderEventMap,
	type ProviderEvents,
	ProviderRpcErrorCode,
	type RequestArguments,
} from "./types.js";

const textEncoder = new TextEncoder();

function bigintToMinimalBytes(n: bigint): Uint8Array {
	if (n === 0n) return new Uint8Array(0);
	let hex = n.toString(16);
	if (hex.length % 2 !== 0) hex = `0${hex}`;
	return Hex.toBytes(`0x${hex}`);
}

/**
 * In-Memory Provider configuration options
 */
export interface InMemoryProviderOptions {
	/** Chain ID (default: 1) */
	chainId?: number;
	/** Mining mode: auto, interval, or manual (default: auto) */
	mining?: "auto" | "interval" | "manual";
	/** Mining interval in ms (when mode is 'interval') */
	miningInterval?: number;
	/** Initial accounts with balances */
	accounts?: Array<{
		address: string;
		balance: string;
		privateKey?: string;
	}>;
	/** Initial block number (default: 0) */
	blockNumber?: bigint;
	/** Block gas limit (default: 30000000) */
	blockGasLimit?: bigint;
	/** Base fee per gas (default: 1000000000 = 1 gwei) */
	baseFeePerGas?: bigint;
}

/**
 * Internal account state
 */
interface AccountState {
	balance: bigint;
	nonce: bigint;
	code: Uint8Array;
	storage: Map<string, bigint>;
}

/**
 * Block header data
 */
interface BlockHeader {
	number: bigint;
	hash: string;
	parentHash: string;
	timestamp: bigint;
	gasLimit: bigint;
	gasUsed: bigint;
	baseFeePerGas: bigint;
	coinbase: string;
	difficulty: bigint;
	transactions: string[];
	transactionsRoot: string;
	stateRoot: string;
	receiptsRoot: string;
}

/**
 * Transaction receipt
 */
interface TransactionReceipt {
	transactionHash: string;
	transactionIndex: string;
	blockHash: string;
	blockNumber: string;
	from: string;
	to: string | null;
	cumulativeGasUsed: string;
	gasUsed: string;
	contractAddress: string | null;
	logs: Array<{
		address: string;
		topics: string[];
		data: string;
		blockNumber: string;
		transactionHash: string;
		transactionIndex: string;
		blockHash: string;
		logIndex: string;
	}>;
	status: string;
	logsBloom: string;
}

interface StoredTransaction {
	hash: string;
	nonce: string;
	blockHash: string | null;
	blockNumber: string | null;
	transactionIndex: string | null;
	from: string;
	to: string | null;
	value: string;
	gasPrice: string;
	gas: string;
	input: string;
	v: string;
	r: string;
	s: string;
}

interface RpcCallRequest {
	from?: string;
	to?: string | null;
	value?: string;
	data?: string;
	gas?: string;
}

interface PendingTransactionRequest extends RpcCallRequest {
	from: string;
	hash: string;
}

type ProviderFilter =
	| { type: "block"; lastBlock: bigint }
	| { type: "pendingTx"; txs: string[] }
	| {
			type: "logs";
			params: Record<string, unknown> | undefined;
			lastBlock: bigint;
	  };

interface FormattedBlock {
	number: string;
	hash: string;
	parentHash: string;
	timestamp: string;
	gasLimit: string;
	gasUsed: string;
	baseFeePerGas: string;
	miner: string;
	difficulty: string;
	totalDifficulty: string;
	extraData: string;
	size: string;
	nonce: string;
	mixHash: string;
	sha3Uncles: string;
	logsBloom: string;
	transactionsRoot: string;
	stateRoot: string;
	receiptsRoot: string;
	transactions: Array<StoredTransaction | undefined> | string[];
	uncles: unknown[];
}

/**
 * In-Memory Provider implementation
 *
 * Keeps accounts, blocks and receipts in memory for tests that need no node.
 *
 * ## Features
 *
 * - **Value transfers** - Transactions move balances and produce receipts
 * - **State management** - In-memory state with snapshot/revert capabilities
 * - **Instant mining** - Configurable block production (auto/interval/manual)
 * - **Testing utilities** - Set balances, code and storage, manipulate time
 * - **Zero latency** - No network requests, instant responses
 *
 * ## Limitations
 *
 * The provider does not execute bytecode. Use a node such as Anvil through
 * `HttpProvider` to test contract behavior.
 *
 * - `eth_call` to a contract returns `0x`.
 * - A transaction to a contract succeeds without running its code. A deployment
 *   stores the transaction data as the contract code and runs no constructor.
 * - Receipts have no logs. `eth_getLogs` and log filters are always empty.
 * - Gas amounts depend on the calldata size only.
 * - `eth_sendRawTransaction` returns the transaction hash and changes no state.
 *
 * @example
 * ```typescript
 * const provider = new InMemoryProvider({
 *   chainId: 1,
 *   accounts: [
 *     {
 *       address: '0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0',
 *       balance: '0x56bc75e2d63100000' // 100 ETH
 *     }
 *   ]
 * });
 *
 * // Transfer 1 ETH and mine it
 * const hash = await provider.request({
 *   method: 'eth_sendTransaction',
 *   params: [{ from: '0x...', to: '0x...', value: '0xde0b6b3a7640000' }]
 * });
 * ```
 */
export class InMemoryProvider implements Provider {
	// Configuration
	private chainId: number;
	private miningMode: "auto" | "interval" | "manual";
	private miningInterval: number;
	private miningIntervalId: ReturnType<typeof setInterval> | null = null;
	private blockGasLimit: bigint;
	private baseFeePerGas: bigint;

	// State
	private accounts: Map<string, AccountState> = new Map();
	private transientStorage: Map<string, Map<string, bigint>> = new Map();
	private blocks: Map<bigint, BlockHeader> = new Map();
	private blocksByHash: Map<string, BlockHeader> = new Map();
	private transactions: Map<string, StoredTransaction> = new Map();
	private receipts: Map<string, TransactionReceipt> = new Map();
	private pendingTransactions: PendingTransactionRequest[] = [];
	// Keep mock transaction identifiers unique even across snapshot reverts.
	private nextTransactionId = 0n;
	private genesisBlockNumber: bigint;
	private currentBlockNumber: bigint;
	private currentTimestamp: bigint;
	private nextBlockTimestamp: bigint | null = null;
	private filters: Map<string, ProviderFilter> = new Map();
	private filterIdCounter = 0;
	private headQueues: Set<BlockHeader[]> = new Set();
	private coinbase = "0x0000000000000000000000000000000000000000";
	private destroyed = false;

	// Snapshots for revert functionality
	private snapshots: Map<
		string,
		{
			accounts: Map<string, AccountState>;
			blockNumber: bigint;
			timestamp: bigint;
			nextBlockTimestamp: bigint | null;
			pendingTransactions: PendingTransactionRequest[];
			coinbase: string;
		}
	> = new Map();
	private snapshotIdCounter = 0;

	private eventListeners: Map<ProviderEvent, Set<ProviderEventListener>> =
		new Map();

	constructor(options: InMemoryProviderOptions = {}) {
		this.chainId = options.chainId ?? 1;
		this.miningMode = options.mining ?? "auto";
		this.miningInterval = options.miningInterval ?? 1000;
		this.blockGasLimit = options.blockGasLimit ?? 30000000n;
		this.baseFeePerGas = options.baseFeePerGas ?? 1000000000n; // 1 gwei
		this.genesisBlockNumber = options.blockNumber ?? 0n;
		this.currentBlockNumber = this.genesisBlockNumber;
		this.currentTimestamp = BigInt(Math.floor(Date.now() / 1000));

		// Initialize accounts
		if (options.accounts) {
			for (const account of options.accounts) {
				const addr = account.address.toLowerCase();
				this.accounts.set(addr, {
					balance: BigInt(account.balance),
					nonce: 0n,
					code: new Uint8Array(0),
					storage: new Map(),
				});
			}
		}

		// Create genesis block
		this.createBlock();

		// Start interval mining if configured
		if (this.miningMode === "interval") {
			this.startIntervalMining();
		}
	}

	/**
	 * Get or create account state
	 */
	private getOrCreateAccount(addr: string): AccountState {
		let account = this.accounts.get(addr);
		if (!account) {
			account = {
				balance: 0n,
				nonce: 0n,
				code: new Uint8Array(0),
				storage: new Map(),
			};
			this.accounts.set(addr, account);
		}
		return account;
	}

	private revertSnapshot(id: string): boolean {
		const snapshot = this.snapshots.get(id);
		if (!snapshot) return false;

		// Blocks are append-only. Drop all indexes for the discarded suffix.
		for (
			let height = this.currentBlockNumber;
			height > snapshot.blockNumber;
			height--
		) {
			const block = this.blocks.get(height);
			if (!block) continue;
			for (const hash of block.transactions) {
				this.transactions.delete(hash);
				this.receipts.delete(hash);
			}
			this.blocksByHash.delete(block.hash);
			this.blocks.delete(height);
		}
		this.accounts = snapshot.accounts;
		this.currentBlockNumber = snapshot.blockNumber;
		this.currentTimestamp = snapshot.timestamp;
		this.nextBlockTimestamp = snapshot.nextBlockTimestamp;
		this.pendingTransactions = snapshot.pendingTransactions;
		this.coinbase = snapshot.coinbase;
		for (const filter of this.filters.values()) {
			if ("lastBlock" in filter && filter.lastBlock > snapshot.blockNumber) {
				filter.lastBlock = snapshot.blockNumber;
			}
		}
		// Multiple snapshots can share a height, so compare creation order.
		for (const key of this.snapshots.keys()) {
			if (BigInt(key) >= BigInt(id)) this.snapshots.delete(key);
		}
		return true;
	}

	/**
	 * Create a new block
	 */
	private createBlock(): BlockHeader {
		const isGenesis = this.blocks.size === 0;
		const parentBlock = isGenesis
			? undefined
			: this.blocks.get(this.currentBlockNumber);
		const parentHash = parentBlock?.hash ?? `0x${"0".repeat(64)}`;

		const blockNumber = isGenesis
			? this.genesisBlockNumber
			: this.currentBlockNumber + 1n;
		const blockHash = this.keccakString(
			`block-${blockNumber}-${this.currentTimestamp}-${parentHash}-${this.pendingTransactions.length}`,
		);

		const block: BlockHeader = {
			number: blockNumber,
			hash: blockHash,
			parentHash,
			timestamp: this.currentTimestamp,
			gasLimit: this.blockGasLimit,
			gasUsed: 0n,
			baseFeePerGas: this.baseFeePerGas,
			coinbase: this.coinbase,
			difficulty: 0n,
			transactions: [],
			transactionsRoot: `0x${"0".repeat(64)}`,
			stateRoot: `0x${"0".repeat(64)}`,
			receiptsRoot: `0x${"0".repeat(64)}`,
		};

		for (const tx of this.pendingTransactions) {
			this.executeTx(tx, block);
		}
		this.pendingTransactions = [];
		this.transientStorage.clear();

		this.blocks.set(blockNumber, block);
		this.blocksByHash.set(blockHash, block);
		this.currentBlockNumber = blockNumber;

		for (const queue of this.headQueues) queue.push(block);

		// Emit newHeads event
		this.emit("message", {
			type: "eth_subscription",
			data: { subscription: "newHeads", result: this.formatBlock(block) },
		});

		return block;
	}

	/**
	 * Compute Keccak-256 hash of a UTF-8 string as 0x-prefixed 32-byte hex.
	 */
	private keccakString(input: string): string {
		return Hex.fromBytes(keccak256(textEncoder.encode(input)));
	}

	/**
	 * Format block for JSON-RPC response
	 */
	private formatBlock(
		block: BlockHeader,
		fullTransactions = false,
	): FormattedBlock {
		return {
			number: `0x${block.number.toString(16)}`,
			hash: block.hash,
			parentHash: block.parentHash,
			timestamp: `0x${block.timestamp.toString(16)}`,
			gasLimit: `0x${block.gasLimit.toString(16)}`,
			gasUsed: `0x${block.gasUsed.toString(16)}`,
			baseFeePerGas: `0x${block.baseFeePerGas.toString(16)}`,
			miner: block.coinbase,
			difficulty: `0x${block.difficulty.toString(16)}`,
			totalDifficulty: "0x0",
			extraData: "0x",
			size: "0x0",
			nonce: "0x0000000000000000",
			mixHash: `0x${"0".repeat(64)}`,
			sha3Uncles:
				"0x1dcc4de8dec75d7aab85b567b6ccd41ad312451b948a7413f0a142fd40d49347",
			logsBloom: `0x${"0".repeat(512)}`,
			transactionsRoot: block.transactionsRoot,
			stateRoot: block.stateRoot,
			receiptsRoot: block.receiptsRoot,
			transactions: fullTransactions
				? block.transactions.map((hash) => this.transactions.get(hash))
				: [...block.transactions],
			uncles: [],
		};
	}

	/**
	 * Start interval mining
	 */
	private startIntervalMining(): void {
		this.miningIntervalId = setInterval(() => {
			this.mine();
		}, this.miningInterval);
	}

	/**
	 * Stop interval mining
	 */
	private stopIntervalMining(): void {
		if (this.miningIntervalId) {
			clearInterval(this.miningIntervalId);
			this.miningIntervalId = null;
		}
	}

	/**
	 * Mine pending transactions into a new block
	 */
	private mine(): BlockHeader {
		// Use next block timestamp if set, otherwise use current time
		if (this.nextBlockTimestamp !== null) {
			this.currentTimestamp = this.nextBlockTimestamp;
			this.nextBlockTimestamp = null;
		} else {
			// Only update if not manually set - ensure monotonic increase
			const now = BigInt(Math.floor(Date.now() / 1000));
			if (now > this.currentTimestamp) {
				this.currentTimestamp = now;
			} else {
				// Ensure at least 1 second increment
				this.currentTimestamp += 1n;
			}
		}
		return this.createBlock();
	}

	/**
	 * Execute a transaction and record its transaction + receipt in the block.
	 */
	private executeTx(tx: PendingTransactionRequest, block: BlockHeader): void {
		const from = tx.from.toLowerCase();
		const to = tx.to?.toLowerCase() ?? null;
		const value = tx.value ? BigInt(tx.value) : 0n;
		const data = tx.data
			? Hex.toBytes(tx.data as `0x${string}`)
			: new Uint8Array(0);
		const gasLimit = tx.gas ? BigInt(tx.gas) : 21000n;
		const fromAccount = this.getOrCreateAccount(from);
		const senderNonce = fromAccount.nonce;
		fromAccount.nonce += 1n;

		const outcome = this.applyTxTransferAndCode(
			fromAccount,
			from,
			to,
			value,
			data,
			gasLimit,
			senderNonce,
			block,
		);
		this.recordTxOutcome(
			tx,
			block,
			from,
			to,
			value,
			gasLimit,
			senderNonce,
			outcome,
		);
	}

	private applyTxTransferAndCode(
		fromAccount: AccountState,
		from: string,
		to: string | null,
		value: bigint,
		data: Uint8Array,
		gasLimit: bigint,
		senderNonce: bigint,
		block: BlockHeader,
	): { status: string; gasUsed: bigint; contractAddress: string | null } {
		if (value > 0n && fromAccount.balance < value) {
			return { status: "0x0", gasUsed: 21000n, contractAddress: null };
		}
		if (value > 0n) {
			fromAccount.balance -= value;
			if (to) this.getOrCreateAccount(to).balance += value;
		}
		if (to && data.length > 0) {
			const toAccount = this.accounts.get(to);
			if (toAccount && toAccount.code.length > 0) {
				const frame = Frame({
					bytecode: toAccount.code,
					gas: gasLimit,
					caller: Address(from) as AddressType,
					address: Address(to) as AddressType,
					value,
					calldata: data,
				});
				frame.blockNumber = block.number;
				frame.blockTimestamp = this.currentTimestamp;
				frame.blockGasLimit = this.blockGasLimit;
				frame.chainId = BigInt(this.chainId);
				frame.blockBaseFee = this.baseFeePerGas;
				return {
					status: "0x1",
					gasUsed: 21000n + BigInt(data.length * 16),
					contractAddress: null,
				};
			}
		} else if (!to && data.length > 0) {
			const newAddr = this.computeContractAddress(from, senderNonce);
			const newAccount = this.getOrCreateAccount(newAddr);
			newAccount.code = data.slice();
			newAccount.balance += value;
			return {
				status: "0x1",
				gasUsed: 21000n + BigInt(data.length * 200),
				contractAddress: newAddr,
			};
		}
		return { status: "0x1", gasUsed: 21000n, contractAddress: null };
	}

	private recordTxOutcome(
		tx: PendingTransactionRequest,
		block: BlockHeader,
		from: string,
		to: string | null,
		value: bigint,
		gasLimit: bigint,
		senderNonce: bigint,
		outcome: {
			status: string;
			gasUsed: bigint;
			contractAddress: string | null;
		},
	): void {
		const position = {
			blockHash: block.hash,
			blockNumber: `0x${block.number.toString(16)}`,
			transactionIndex: `0x${block.transactions.length.toString(16)}`,
		};
		block.transactions.push(tx.hash);
		block.gasUsed += outcome.gasUsed;

		this.transactions.set(tx.hash, {
			hash: tx.hash,
			nonce: `0x${senderNonce.toString(16)}`,
			...position,
			from,
			to,
			value: `0x${value.toString(16)}`,
			gasPrice: `0x${this.baseFeePerGas.toString(16)}`,
			gas: `0x${gasLimit.toString(16)}`,
			input: tx.data ?? "0x",
			v: "0x0",
			r: "0x0",
			s: "0x0",
		});

		this.receipts.set(tx.hash, {
			transactionHash: tx.hash,
			...position,
			from,
			to,
			cumulativeGasUsed: `0x${block.gasUsed.toString(16)}`,
			gasUsed: `0x${outcome.gasUsed.toString(16)}`,
			contractAddress: outcome.contractAddress,
			logs: [],
			status: outcome.status,
			logsBloom: `0x${"0".repeat(512)}`,
		});
	}

	/**
	 * Compute canonical Ethereum CREATE address: keccak256(rlp([sender, nonce]))[12..32].
	 */
	private computeContractAddress(from: string, nonce: bigint): string {
		const encoded = rlpEncode([
			Hex.toBytes(from as `0x${string}`),
			bigintToMinimalBytes(nonce),
		]);
		const digest = keccak256(encoded);
		return Hex.fromBytes(digest.slice(12));
	}

	private handleAccountRpc(method: string, p: unknown[]): unknown {
		if (method === "eth_accounts") return Array.from(this.accounts.keys());
		const account = this.accounts.get((p[0] as string).toLowerCase());
		if (method === "eth_getBalance") {
			return `0x${(account?.balance ?? 0n).toString(16)}`;
		}
		if (method === "eth_getTransactionCount") {
			return `0x${(account?.nonce ?? 0n).toString(16)}`;
		}
		if (method === "eth_getCode") {
			return Hex.fromBytes(account?.code ?? new Uint8Array(0));
		}
		const slot = BigInt(p[1] as string);
		const val = account?.storage.get(slot.toString(16)) ?? 0n;
		return `0x${val.toString(16).padStart(64, "0")}`;
	}

	private handleBlockQueryRpc(method: string, p: unknown[]): unknown {
		const isByHash =
			method === "eth_getBlockByHash" ||
			method === "eth_getBlockTransactionCountByHash" ||
			method === "eth_getTransactionByBlockHashAndIndex";
		const block = isByHash
			? this.blocksByHash.get(p[0] as string)
			: this.resolveBlock(p[0] as string);
		if (!block) return null;

		switch (method) {
			case "eth_getBlockByNumber":
			case "eth_getBlockByHash":
				return this.formatBlock(block, p[1] as boolean);
			case "eth_getBlockTransactionCountByHash":
			case "eth_getBlockTransactionCountByNumber":
				return `0x${block.transactions.length.toString(16)}`;
			case "eth_getTransactionByBlockHashAndIndex":
			case "eth_getTransactionByBlockNumberAndIndex": {
				const txHash = block.transactions[Number(p[1])];
				return txHash ? (this.transactions.get(txHash) ?? null) : null;
			}
			default:
				return block.transactions
					.map((hash) => this.receipts.get(hash))
					.filter(Boolean);
		}
	}

	private handleBlockOrAccountRpc(method: string, p: unknown[]): unknown {
		switch (method) {
			case "net_version":
				return String(this.chainId);
			case "eth_chainId":
				return `0x${this.chainId.toString(16)}`;
			case "eth_syncing":
				return false;
			case "eth_blockNumber":
				return `0x${this.currentBlockNumber.toString(16)}`;
			case "eth_accounts":
			case "eth_getBalance":
			case "eth_getTransactionCount":
			case "eth_getCode":
			case "eth_getStorageAt":
				return this.handleAccountRpc(method, p);
			default:
				return this.handleBlockQueryRpc(method, p);
		}
	}

	private handleTxOrGasRpc(method: string, p: unknown[]): unknown {
		switch (method) {
			case "eth_sendTransaction": {
				const tx = p[0] as Omit<PendingTransactionRequest, "hash">;
				const hash = `0x${(++this.nextTransactionId).toString(16).padStart(64, "0")}`;
				this.pendingTransactions.push({ ...tx, hash });
				if (this.miningMode === "auto") this.mine();
				return hash;
			}
			case "eth_sendRawTransaction": {
				const rawBytes = Hex.toBytes(p[0] as `0x${string}`);
				return Hex.fromBytes(keccak256(rawBytes));
			}
			case "eth_getTransactionByHash":
				return this.transactions.get(p[0] as string) ?? null;
			case "eth_getTransactionReceipt":
				return this.receipts.get(p[0] as string) ?? null;
			case "eth_call":
				return this.handleEthCall(p[0] as RpcCallRequest);
			case "eth_estimateGas": {
				const data = (p[0] as RpcCallRequest)?.data ?? "0x";
				const dataGas = BigInt(Math.max(0, (data.length - 2) / 2) * 16);
				return `0x${(21000n + dataGas).toString(16)}`;
			}
			case "eth_gasPrice":
				return `0x${this.baseFeePerGas.toString(16)}`;
			case "eth_maxPriorityFeePerGas":
				return `0x${(1000000000n).toString(16)}`;
			case "eth_blobBaseFee":
				return "0x1";
			default:
				return this.handleFeeHistory(
					Number(p[0]),
					p[1] as string | undefined,
					p[2] as number[] | undefined,
				);
		}
	}

	private handleEthCall(tx: RpcCallRequest): string {
		const to = tx.to?.toLowerCase();
		const data = tx.data
			? Hex.toBytes(tx.data as `0x${string}`)
			: new Uint8Array(0);
		if (!to) return Hex.fromBytes(keccak256(data));
		const toAccount = this.accounts.get(to);
		if (!toAccount || toAccount.code.length === 0) return "0x";

		const frame = Frame({
			bytecode: toAccount.code,
			gas: tx.gas ? BigInt(tx.gas) : 10000000n,
			caller: Address(
				tx.from?.toLowerCase() ?? `0x${"0".repeat(40)}`,
			) as AddressType,
			address: Address(to) as AddressType,
			value: tx.value ? BigInt(tx.value) : 0n,
			calldata: data,
			isStatic: true,
		});
		frame.blockNumber = this.currentBlockNumber;
		frame.blockTimestamp = this.currentTimestamp;
		frame.blockGasLimit = this.blockGasLimit;
		frame.chainId = BigInt(this.chainId);
		frame.blockBaseFee = this.baseFeePerGas;
		return Hex.fromBytes(frame.output);
	}

	private handleFeeHistory(
		blockCount: number,
		newestTag = "latest",
		percentiles: number[] = [],
	): Record<string, unknown> {
		const newest = this.resolveBlock(newestTag);
		if (!newest) {
			throw new ProviderRpcError(
				JsonRpcErrorCode.INVALID_INPUT,
				`Block not found: ${newestTag}`,
			);
		}
		const available = Number(newest.number - this.genesisBlockNumber) + 1;
		const count = Math.min(Math.max(0, Math.trunc(blockCount) || 0), available);
		const oldestBlock = newest.number - BigInt(Math.max(0, count - 1));
		const baseFeePerGas: string[] = [];
		const gasUsedRatio: number[] = [];
		for (let i = 0; i < count; i++) {
			const block = this.blocks.get(oldestBlock + BigInt(i));
			if (!block) continue;
			baseFeePerGas.push(`0x${block.baseFeePerGas.toString(16)}`);
			gasUsedRatio.push(
				block.gasLimit === 0n
					? 0
					: Number(block.gasUsed) / Number(block.gasLimit),
			);
		}
		// The response also carries the base fee of the block after the range.
		if (count > 0) baseFeePerGas.push(`0x${this.baseFeePerGas.toString(16)}`);
		return {
			oldestBlock: `0x${oldestBlock.toString(16)}`,
			baseFeePerGas,
			gasUsedRatio,
			// Mock transactions pay the base fee exactly, so every tip is zero.
			reward: percentiles.length
				? gasUsedRatio.map(() => percentiles.map(() => "0x0"))
				: [],
		};
	}

	private handleFilterRpc(method: string, p: unknown[]): unknown {
		switch (method) {
			case "eth_newBlockFilter": {
				const id = `0x${(++this.filterIdCounter).toString(16)}`;
				this.filters.set(id, {
					type: "block",
					lastBlock: this.currentBlockNumber,
				});
				return id;
			}
			case "eth_newPendingTransactionFilter": {
				const id = `0x${(++this.filterIdCounter).toString(16)}`;
				this.filters.set(id, { type: "pendingTx", txs: [] });
				return id;
			}
			case "eth_newFilter": {
				const id = `0x${(++this.filterIdCounter).toString(16)}`;
				this.filters.set(id, {
					type: "logs",
					params: p[0] as Record<string, unknown> | undefined,
					lastBlock: this.currentBlockNumber,
				});
				return id;
			}
			case "eth_getFilterChanges": {
				const filter = this.filters.get(p[0] as string);
				if (filter?.type !== "block") return [];
				const changes: string[] = [];
				while (filter.lastBlock < this.currentBlockNumber) {
					filter.lastBlock++;
					const block = this.blocks.get(filter.lastBlock);
					if (block) changes.push(block.hash);
				}
				return changes;
			}
			case "eth_uninstallFilter":
				return this.filters.delete(p[0] as string);
			default:
				return [];
		}
	}

	private handleAnvilRpc(method: string, p: unknown[]): unknown {
		switch (method) {
			case "evm_mine":
				this.mine();
				return "0x0";
			case "evm_setAutomine":
				this.miningMode = (p[0] as boolean) ? "auto" : "manual";
				this.stopIntervalMining();
				return true;
			case "evm_setIntervalMining": {
				const interval = p[0] as number;
				this.stopIntervalMining();
				if (interval > 0) {
					this.miningMode = "interval";
					this.miningInterval = interval;
					this.startIntervalMining();
				} else {
					this.miningMode = "manual";
				}
				return true;
			}
			case "anvil_setBalance":
			case "hardhat_setBalance":
				this.getOrCreateAccount((p[0] as string).toLowerCase()).balance =
					BigInt(p[1] as string);
				return true;
			case "anvil_setCode":
			case "hardhat_setCode":
				this.getOrCreateAccount((p[0] as string).toLowerCase()).code =
					Hex.toBytes(p[1] as `0x${string}`);
				return true;
			case "anvil_setNonce":
			case "hardhat_setNonce":
				this.getOrCreateAccount((p[0] as string).toLowerCase()).nonce = BigInt(
					p[1] as string,
				);
				return true;
			case "anvil_setStorageAt":
			case "hardhat_setStorageAt":
				this.getOrCreateAccount((p[0] as string).toLowerCase()).storage.set(
					BigInt(p[1] as string).toString(16),
					BigInt(p[2] as string),
				);
				return true;
			case "evm_snapshot": {
				const id = `0x${(++this.snapshotIdCounter).toString(16)}`;
				this.snapshots.set(id, {
					accounts: new Map(
						Array.from(this.accounts.entries()).map(([k, v]) => [
							k,
							{ ...v, code: v.code.slice(), storage: new Map(v.storage) },
						]),
					),
					blockNumber: this.currentBlockNumber,
					timestamp: this.currentTimestamp,
					nextBlockTimestamp: this.nextBlockTimestamp,
					pendingTransactions: this.pendingTransactions.slice(),
					coinbase: this.coinbase,
				});
				return id;
			}
			case "evm_revert":
				return this.revertSnapshot(p[0] as string);
			case "evm_increaseTime": {
				const base = this.nextBlockTimestamp ?? this.currentTimestamp;
				this.nextBlockTimestamp = base + BigInt(p[0] as number);
				return `0x${this.nextBlockTimestamp.toString(16)}`;
			}
			case "evm_setNextBlockTimestamp": {
				const ts = BigInt(p[0] as number);
				this.nextBlockTimestamp = ts;
				return `0x${ts.toString(16)}`;
			}
			default:
				this.coinbase = (p[0] as string).toLowerCase();
				return true;
		}
	}

	/**
	 * EIP-1193 request method
	 */
	async request(args: RequestArguments): Promise<unknown> {
		const { method, params = [] } = args;
		const p = Array.isArray(params) ? params : [params];

		switch (method) {
			case "net_version":
			case "eth_chainId":
			case "eth_syncing":
			case "eth_blockNumber":
			case "eth_getBlockByNumber":
			case "eth_getBlockByHash":
			case "eth_accounts":
			case "eth_getBalance":
			case "eth_getTransactionCount":
			case "eth_getCode":
			case "eth_getStorageAt":
			case "eth_getBlockTransactionCountByHash":
			case "eth_getBlockTransactionCountByNumber":
			case "eth_getTransactionByBlockHashAndIndex":
			case "eth_getTransactionByBlockNumberAndIndex":
			case "eth_getBlockReceipts":
				return this.handleBlockOrAccountRpc(method, p);

			case "eth_sendTransaction":
			case "eth_sendRawTransaction":
			case "eth_getTransactionByHash":
			case "eth_getTransactionReceipt":
			case "eth_call":
			case "eth_estimateGas":
			case "eth_gasPrice":
			case "eth_maxPriorityFeePerGas":
			case "eth_feeHistory":
			case "eth_blobBaseFee":
				return this.handleTxOrGasRpc(method, p);

			case "eth_newBlockFilter":
			case "eth_newPendingTransactionFilter":
			case "eth_newFilter":
			case "eth_getFilterChanges":
			case "eth_getFilterLogs":
			case "eth_getLogs":
			case "eth_uninstallFilter":
				return this.handleFilterRpc(method, p);

			case "evm_mine":
			case "evm_setAutomine":
			case "evm_setIntervalMining":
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
			case "evm_increaseTime":
			case "evm_setNextBlockTimestamp":
			case "anvil_setCoinbase":
			case "hardhat_setCoinbase":
				return this.handleAnvilRpc(method, p);

			case "eth_coinbase":
				return this.coinbase;
			case "web3_clientVersion":
				return "Voltaire/InMemoryProvider/1.0.0";
			case "web3_sha3": {
				const input = p[0] as string;
				const bytes =
					typeof input === "string" && input.startsWith("0x")
						? Hex.toBytes(input as `0x${string}`)
						: textEncoder.encode(String(input ?? ""));
				return Hex.fromBytes(keccak256(bytes));
			}
			case "eth_getUncleCountByBlockHash":
			case "eth_getUncleCountByBlockNumber":
				return "0x0";
			case "eth_createAccessList":
				return { accessList: [], gasUsed: "0x5208" };

			case "eth_sign":
			case "eth_signTransaction":
			case "eth_signTypedData":
			case "eth_signTypedData_v4":
				throw new ProviderRpcError(
					ProviderRpcErrorCode.UnsupportedMethod,
					"Signing not supported in InMemoryProvider",
				);
			case "eth_getProof":
			case "eth_simulateV1":
				throw new ProviderRpcError(
					ProviderRpcErrorCode.UnsupportedMethod,
					`${method} not implemented`,
				);
			default:
				if (method.startsWith("debug_")) {
					throw new ProviderRpcError(
						ProviderRpcErrorCode.UnsupportedMethod,
						"Debug methods not implemented",
					);
				}
				if (method.startsWith("engine_")) {
					throw new ProviderRpcError(
						ProviderRpcErrorCode.UnsupportedMethod,
						"Engine API not supported",
					);
				}
				throw new ProviderRpcError(
					JsonRpcErrorCode.METHOD_NOT_FOUND,
					`Method not found: ${method}`,
				);
		}
	}

	/**
	 * Resolve block tag to block header
	 */
	private resolveBlock(tag: string): BlockHeader | undefined {
		if (
			tag === "latest" ||
			tag === "pending" ||
			tag === "safe" ||
			tag === "finalized"
		) {
			return this.blocks.get(this.currentBlockNumber);
		}
		if (tag === "earliest") {
			return this.blocks.get(this.genesisBlockNumber);
		}
		const num = BigInt(tag);
		return this.blocks.get(num);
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
	 * Emit event to all listeners
	 */
	private emit<E extends ProviderEvent>(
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

	/**
	 * Cleanup resources
	 */
	destroy(): void {
		this.destroyed = true;
		this.stopIntervalMining();
		this.eventListeners.clear();
		this.filters.clear();
		this.snapshots.clear();
	}

	// Async generators for events
	events: ProviderEvents = {
		newHeads: async function* (this: InMemoryProvider) {
			const queue: BlockHeader[] = [];
			this.headQueues.add(queue);
			try {
				while (!this.destroyed) {
					await new Promise((resolve) => setTimeout(resolve, 100));
					while (!this.destroyed) {
						const block = queue.shift();
						if (!block) break;
						yield this.formatBlock(block);
					}
				}
			} finally {
				this.headQueues.delete(queue);
			}
		}.bind(this),

		logs: async function* (
			this: InMemoryProvider,
			_params?: Record<string, unknown>,
		) {
			while (!this.destroyed) {
				await new Promise((resolve) => setTimeout(resolve, 100));
			}
		}.bind(this),

		newPendingTransactions: async function* (this: InMemoryProvider) {
			const seen = new Set<string>();
			while (!this.destroyed) {
				await new Promise((resolve) => setTimeout(resolve, 100));
				if (this.destroyed) return;
				for (const tx of this.pendingTransactions) {
					if (!seen.has(tx.hash)) {
						seen.add(tx.hash);
						yield tx.hash;
					}
				}
			}
		}.bind(this),

		syncing: async function* (this: InMemoryProvider) {
			yield false;
		}.bind(this),
	};
}
