/**
 * Fork Provider
 *
 * Provider implementation that forks from an upstream RPC node at a specific block.
 * Uses StateManager + Blockchain FFI for state and block operations.
 *
 * @module provider/ForkProvider
 */
import type { ForkProviderOptions } from "./ForkProviderOptions.js";
import type { Provider } from "./Provider.js";
import { type ProviderEvent, type ProviderEventMap, type RequestArguments } from "./types.js";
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
 *
 * The chain ends at the fork block. Reads at a later block fail with
 * "Block not found", and lookups of later blocks or transactions return null.
 * Fee suggestions such as `eth_gasPrice` and node status describe upstream.
 * Every other method is rejected with code 4200, because upstream would answer
 * it from the live chain. That covers transactions, signing, subscriptions,
 * block filters and all `trace_*` methods.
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
export declare class ForkProvider implements Provider {
    private chainId;
    private forkBlockNumber;
    private forkBlockHash?;
    private stateManager;
    private blockchain;
    private rpcClient;
    private _ffiOptions;
    private _ffiInitialized;
    private _ffiLoadPromise;
    private localWrites;
    private eventListeners;
    constructor(options: ForkProviderOptions);
    /**
     * Initialize StateManager + Blockchain FFI layers
     * Stores options for lazy loading (FFI loaded on first request)
     */
    private initializeFFI;
    /**
     * Ensure FFI is loaded (lazy initialization, deduplicated across concurrent requests).
     */
    private ensureFFILoaded;
    private loadFFIOnce;
    private handleBlockRpc;
    private handleStateRpc;
    private handleAnvilRpc;
    /**
     * EIP-1193 request method
     */
    request(args: RequestArguments): Promise<unknown>;
    /** Check for a block number, as a hex quantity, after the fork point. */
    private isAfterFork;
    private blockNotFound;
    private blockError;
    /** Reject other spellings of a block, which a lenient upstream may accept. */
    private assertBlockTag;
    /** Locate a block parameter: a tag, number, hash or EIP-1898 identifier. */
    private locateBlock;
    private locateBlockHash;
    /**
     * Send a request upstream as if the chain ended at the fork block.
     * Upstream would otherwise resolve blocks against the live chain.
     */
    private requestUpstream;
    /** Look up a transaction or receipt that the fork has, or answer null. */
    private lookUpTransaction;
    /** Ask upstream about a transaction only if the fork has it. */
    private requestTransactionDetails;
    private requestLogs;
    private writesTo;
    /** Read the current values of local writes as state overrides. */
    private readLocalWrites;
    /**
     * Resolve block tag to block number
     */
    private resolveBlockTag;
    /**
     * Format block for JSON-RPC response
     */
    private formatBlock;
    /**
     * Register event listener
     */
    on<E extends ProviderEvent>(event: E, listener: (...args: ProviderEventMap[E]) => void): this;
    /**
     * Remove event listener
     */
    removeListener<E extends ProviderEvent>(event: E, listener: (...args: ProviderEventMap[E]) => void): this;
    /**
     * Cleanup resources
     */
    destroy(): void;
}
//# sourceMappingURL=ForkProvider.d.ts.map