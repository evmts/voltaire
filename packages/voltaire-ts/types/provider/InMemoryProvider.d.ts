/**
 * In-Memory Provider
 *
 * Provider implementation that keeps accounts, blocks and receipts in memory for
 * testing and development. It applies value transfers and does not execute bytecode.
 *
 * @module provider/InMemoryProvider
 */
import type { Provider } from "./Provider.js";
import { type ProviderEvent, type ProviderEventMap, type ProviderEvents, type RequestArguments } from "./types.js";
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
export declare class InMemoryProvider implements Provider {
    private chainId;
    private miningMode;
    private miningInterval;
    private miningIntervalId;
    private blockGasLimit;
    private baseFeePerGas;
    private accounts;
    private transientStorage;
    private blocks;
    private blocksByHash;
    private transactions;
    private receipts;
    private pendingTransactions;
    private nextTransactionId;
    private genesisBlockNumber;
    private currentBlockNumber;
    private currentTimestamp;
    private nextBlockTimestamp;
    private filters;
    private filterIdCounter;
    private headQueues;
    private coinbase;
    private destroyed;
    private snapshots;
    private snapshotIdCounter;
    private eventListeners;
    constructor(options?: InMemoryProviderOptions);
    /**
     * Get or create account state
     */
    private getOrCreateAccount;
    private revertSnapshot;
    /**
     * Create a new block
     */
    private createBlock;
    /**
     * Compute Keccak-256 hash of a UTF-8 string as 0x-prefixed 32-byte hex.
     */
    private keccakString;
    /**
     * Format block for JSON-RPC response
     */
    private formatBlock;
    /**
     * Start interval mining
     */
    private startIntervalMining;
    /**
     * Stop interval mining
     */
    private stopIntervalMining;
    /**
     * Mine pending transactions into a new block
     */
    private mine;
    /**
     * Execute a transaction and record its transaction + receipt in the block.
     */
    private executeTx;
    private applyTxTransferAndCode;
    private recordTxOutcome;
    /**
     * Compute canonical Ethereum CREATE address: keccak256(rlp([sender, nonce]))[12..32].
     */
    private computeContractAddress;
    private handleAccountRpc;
    private handleBlockQueryRpc;
    private handleBlockOrAccountRpc;
    private handleTxOrGasRpc;
    private handleEthCall;
    private handleFeeHistory;
    private handleFilterRpc;
    private handleAnvilRpc;
    /**
     * EIP-1193 request method
     */
    request(args: RequestArguments): Promise<unknown>;
    /**
     * Resolve block tag to block header
     */
    private resolveBlock;
    /**
     * Register event listener
     */
    on<E extends ProviderEvent>(event: E, listener: (...args: ProviderEventMap[E]) => void): this;
    /**
     * Remove event listener
     */
    removeListener<E extends ProviderEvent>(event: E, listener: (...args: ProviderEventMap[E]) => void): this;
    /**
     * Emit event to all listeners
     */
    private emit;
    /**
     * Cleanup resources
     */
    destroy(): void;
    events: ProviderEvents;
}
//# sourceMappingURL=InMemoryProvider.d.ts.map