/**
 * TransactionStream Factory
 *
 * Creates TransactionStream instances for watching transactions.
 *
 * @module transaction/TransactionStream
 */

import { fromRpc as parseReceipt } from "../primitives/Receipt/fromRpc.js";
import { bytesToHex } from "./bytesToHex.js";
import { hexToBytes } from "./hexToBytes.js";
import { matchesFilter, normalizeFilter } from "./matchesFilter.js";
import { parsePendingTransaction } from "./parsePendingTransaction.js";
import { sleep } from "./sleep.js";

/**
 * @typedef {import('./TransactionStreamType.js').TransactionStreamConstructorOptions} TransactionStreamConstructorOptions
 * @typedef {import('./TransactionStreamType.js').TransactionStream} TransactionStreamInstance
 * @typedef {import('./TransactionStreamType.js').WatchPendingOptions} WatchPendingOptions
 * @typedef {import('./TransactionStreamType.js').WatchConfirmedOptions} WatchConfirmedOptions
 * @typedef {import('./TransactionStreamType.js').TrackOptions} TrackOptions
 * @typedef {import('./TransactionStreamType.js').PendingTransactionEvent} PendingTransactionEvent
 * @typedef {import('./TransactionStreamType.js').ConfirmedTransactionEvent} ConfirmedTransactionEvent
 * @typedef {import('./TransactionStreamType.js').TransactionStreamEvent} TransactionStreamEvent
 * @typedef {import('./TransactionStreamType.js').PendingTransaction} PendingTransaction
 * @typedef {import('./TransactionStreamType.js').ConfirmedTransaction} ConfirmedTransaction
 * @typedef {import('./TransactionStreamType.js').TransactionFilter} TransactionFilter
 */

const DEFAULT_POLLING_INTERVAL = 1000;
const DEFAULT_TIMEOUT = 300000;

/**
 * Sleep with AbortSignal support, swallowing abort rejection so generator loops exit cleanly.
 * @param {number} ms
 * @param {AbortSignal | undefined} signal
 * @returns {Promise<void>}
 */
async function sleepQuiet(ms, signal) {
	try {
		await sleep(ms, signal);
	} catch {
		// Aborted: caller loop checks signal.aborted and exits cleanly
	}
}

/**
 * @param {any} provider
 * @returns {Promise<bigint>}
 */
async function fetchBlockNumber(provider) {
	const result = await provider.request({ method: "eth_blockNumber" });
	return BigInt(/** @type {string} */ (result));
}

/**
 * @template T
 * @param {() => Promise<T>} read
 * @param {WatchPendingOptions} opts
 * @returns {Promise<T | undefined>}
 */
async function retryRead(read, { signal, retry = {} }) {
	const { maxRetries = 3, initialDelay = 1000, maxDelay = 30000 } = retry;
	for (let attempt = 0; !signal?.aborted; attempt++) {
		try {
			return await read();
		} catch (error) {
			if (signal?.aborted) return undefined;
			if (attempt >= maxRetries) throw error;
			await sleepQuiet(Math.min(maxDelay, initialDelay * 2 ** attempt), signal);
		}
	}
	return undefined;
}

/**
 * @param {ConfirmedTransaction[]} batch
 * @param {bigint} chainHead
 * @param {AbortSignal} [signal]
 * @returns {Generator<ConfirmedTransactionEvent>}
 */
function* confirmedEvents(batch, chainHead, signal) {
	for (const transaction of batch) {
		if (signal?.aborted) return;
		yield {
			type: "confirmed",
			transaction,
			metadata: { chainHead, timestamp: Date.now() },
		};
	}
}

/**
 * Detect unsupported-method errors across EIP-1193 and JSON-RPC error shapes.
 * @param {unknown} error
 * @returns {boolean}
 */
function isUnsupportedMethod(error) {
	if (!error || typeof error !== "object") return false;
	const { code, message } =
		/** @type {{ code?: unknown; message?: unknown }} */ (error);
	if (code === -32601) return true;
	const msg = String(message ?? "").toLowerCase();
	return (
		msg.includes("method not found") ||
		msg.includes("not supported") ||
		msg.includes("unknown method")
	);
}

/**
 * @param {any} provider
 * @param {{ blockReceiptsSupported: boolean }} caps
 * @param {string} blockHash
 * @returns {Promise<Map<string, any> | null>}
 */
async function tryBlockReceiptsMap(provider, caps, blockHash) {
	if (!caps.blockReceiptsSupported) return null;
	try {
		const rawReceipts = /** @type {any[] | null} */ (
			await provider.request({
				method: "eth_getBlockReceipts",
				params: [blockHash],
			})
		);
		if (!Array.isArray(rawReceipts)) return null;
		const map = new Map();
		for (const r of rawReceipts) {
			if (r?.transactionHash) map.set(r.transactionHash.toLowerCase(), r);
		}
		return map;
	} catch (error) {
		if (isUnsupportedMethod(error)) caps.blockReceiptsSupported = false;
		return null;
	}
}

/**
 * Fetch and verify a single transaction's receipt against its containing block.
 * @param {any} provider
 * @param {Map<string, any> | null} blockReceipts
 * @param {string} blockHash
 * @param {any} raw
 * @param {any} parsed
 * @returns {Promise<ConfirmedTransaction>}
 */
async function resolveConfirmedTx(
	provider,
	blockReceipts,
	blockHash,
	raw,
	parsed,
) {
	const rawReceipt =
		blockReceipts?.get(raw.hash.toLowerCase()) ??
		(await provider.request({
			method: "eth_getTransactionReceipt",
			params: [raw.hash],
		}));
	if (
		!rawReceipt ||
		rawReceipt.blockHash !== blockHash ||
		rawReceipt.transactionHash !== raw.hash
	) {
		throw new Error(`Missing or inconsistent receipt for ${raw.hash}`);
	}
	const receipt = parseReceipt(rawReceipt);
	return {
		...parsed,
		blockHash: receipt.blockHash,
		blockNumber: receipt.blockNumber,
		transactionIndex: receipt.transactionIndex,
		receipt,
	};
}

/**
 * Resolve all matching confirmed transactions in a block atomically.
 * @param {any} provider
 * @param {{ blockReceiptsSupported: boolean }} caps
 * @param {bigint} height
 * @param {WatchConfirmedOptions} opts
 * @param {import('./matchesFilter.js').NormalizedTransactionFilter | undefined} normFilter
 * @returns {Promise<ConfirmedTransaction[]>}
 */
async function readConfirmedBlock(provider, caps, height, opts, normFilter) {
	const block = await provider.request({
		method: "eth_getBlockByNumber",
		params: [`0x${height.toString(16)}`, true],
	});
	if (!block) throw new Error(`Block ${height} unavailable`);

	const matched = [];
	for (const tx of block.transactions) {
		if (opts.signal?.aborted) return [];
		if (typeof tx === "string") throw new Error("Expected full transactions");
		const parsed = parsePendingTransaction(tx);
		if (matchesFilter(parsed, normFilter)) matched.push({ raw: tx, parsed });
	}
	if (matched.length === 0) return [];

	const blockReceipts = await tryBlockReceiptsMap(provider, caps, block.hash);
	const transactions = [];
	for (const { raw, parsed } of matched) {
		if (opts.signal?.aborted) return [];
		transactions.push(
			await resolveConfirmedTx(
				provider,
				blockReceipts,
				block.hash,
				raw,
				parsed,
			),
		);
	}
	return transactions;
}

/**
 * Evict oldest entries when seen hash cache grows past cap.
 * @param {Set<string>} seenHashes
 */
function pruneSeenHashes(seenHashes) {
	if (seenHashes.size <= 10000) return;
	let removed = 0;
	for (const h of seenHashes) {
		seenHashes.delete(h);
		if (++removed >= 5000) break;
	}
}

/**
 * Poll pending transactions once and yield newly seen matching events.
 * @param {any} provider
 * @param {Set<string>} seenHashes
 * @param {import('./matchesFilter.js').NormalizedTransactionFilter | undefined} normFilter
 * @param {WatchPendingOptions} opts
 * @returns {AsyncGenerator<PendingTransactionEvent>}
 */
async function* pollPendingTick(provider, seenHashes, normFilter, opts) {
	const pendingTxs = await retryRead(
		() => provider.request({ method: "eth_pendingTransactions" }),
		opts,
	);
	if (opts.signal?.aborted) return;
	const chainHead = await retryRead(() => fetchBlockNumber(provider), opts);
	if (chainHead === undefined) return;

	for (const tx of pendingTxs || []) {
		if (opts.signal?.aborted) return;
		if (!tx?.hash || seenHashes.has(tx.hash)) continue;
		seenHashes.add(tx.hash);
		const parsed = parsePendingTransaction(tx);
		if (!matchesFilter(parsed, normFilter)) continue;
		yield/** @type {PendingTransactionEvent} */ ({
			type: "pending",
			transaction: parsed,
			metadata: { chainHead, timestamp: Date.now() },
		});
	}
	pruneSeenHashes(seenHashes);
}

/**
 * Watch for pending transactions in the mempool.
 * @param {any} provider
 * @param {WatchPendingOptions} opts
 * @returns {AsyncGenerator<PendingTransactionEvent>}
 */
async function* runWatchPending(provider, opts) {
	const { filter, pollingInterval = DEFAULT_POLLING_INTERVAL, signal } = opts;
	const normFilter = normalizeFilter(filter);
	const seenHashes = new Set();

	while (!signal?.aborted) {
		yield* pollPendingTick(provider, seenHashes, normFilter, opts);
		if (signal?.aborted) return;
		await sleepQuiet(pollingInterval, signal);
	}
}

/**
 * Watch confirmed transactions across newly finalized blocks.
 * @param {any} provider
 * @param {{ blockReceiptsSupported: boolean }} caps
 * @param {WatchConfirmedOptions} opts
 * @returns {AsyncGenerator<ConfirmedTransactionEvent>}
 */
async function* runWatchConfirmed(provider, caps, opts) {
	const { pollingInterval = DEFAULT_POLLING_INTERVAL, signal } = opts;
	const confirmations = Math.max(1, opts.confirmations ?? 1);
	const normFilter = normalizeFilter(opts.filter);
	let nextBlock = opts.fromBlock;

	while (!signal?.aborted) {
		const chainHead = await retryRead(() => fetchBlockNumber(provider), opts);
		if (chainHead === undefined) return;
		nextBlock ??= chainHead;
		const confirmedBlock = chainHead - BigInt(confirmations - 1);
		while (nextBlock <= confirmedBlock) {
			const height = nextBlock;
			const batch = await retryRead(
				() => readConfirmedBlock(provider, caps, height, opts, normFilter),
				opts,
			);
			if (!batch || signal?.aborted) return;
			yield* confirmedEvents(batch, chainHead, signal);
			nextBlock++;
		}
		await sleepQuiet(pollingInterval, signal);
	}
}

/**
 * Build a confirmed transaction event from raw tx + receipt.
 * @param {any} tx
 * @param {any} rawReceipt
 * @param {bigint} chainHead
 * @returns {TransactionStreamEvent}
 */
function buildConfirmedTxEvent(tx, rawReceipt, chainHead) {
	const result = parseReceipt(rawReceipt);
	return {
		type: "confirmed",
		transaction: {
			...parsePendingTransaction(tx),
			blockHash: result.blockHash,
			blockNumber: result.blockNumber,
			transactionIndex: result.transactionIndex,
			receipt: result,
		},
		metadata: { chainHead, timestamp: Date.now() },
	};
}

/**
 * Evaluate one polling tick for a tracked transaction.
 * @param {any} provider
 * @param {string} hashHex
 * @param {number} confirmations
 * @param {"unknown" | "pending" | "confirmed"} lastState
 * @returns {Promise<{ event?: TransactionStreamEvent; done: boolean; nextState: "unknown" | "pending" | "confirmed"; chainHead: bigint }>}
 */
async function pollTrackedTx(provider, hashHex, confirmations, lastState) {
	const chainHead = await fetchBlockNumber(provider);
	const tx = await provider.request({
		method: "eth_getTransactionByHash",
		params: [hashHex],
	});

	if (!tx) {
		if (lastState !== "pending") {
			return { done: false, nextState: lastState, chainHead };
		}
		return {
			done: true,
			nextState: lastState,
			chainHead,
			event: {
				type: "dropped",
				hash: /** @type {any} */ (hexToBytes(hashHex)),
				reason: "unknown",
				metadata: { chainHead, timestamp: Date.now() },
			},
		};
	}

	if (tx.hash?.toLowerCase() !== hashHex.toLowerCase()) {
		return { done: false, nextState: lastState, chainHead };
	}
	if (tx.blockNumber) {
		const confirms = chainHead - BigInt(tx.blockNumber) + 1n;
		if (confirms >= BigInt(confirmations)) {
			const rawReceipt = await provider.request({
				method: "eth_getTransactionReceipt",
				params: [hashHex],
			});
			if (
				rawReceipt?.transactionHash?.toLowerCase() === hashHex.toLowerCase() &&
				(!tx.blockHash ||
					rawReceipt.blockHash?.toLowerCase() === tx.blockHash.toLowerCase())
			) {
				return {
					done: true,
					nextState: "confirmed",
					chainHead,
					event: buildConfirmedTxEvent(tx, rawReceipt, chainHead),
				};
			}
		}
		return { done: false, nextState: lastState, chainHead };
	}

	if (lastState === "pending") {
		return { done: false, nextState: lastState, chainHead };
	}
	return {
		done: false,
		nextState: "pending",
		chainHead,
		event: {
			type: "pending",
			transaction: parsePendingTransaction(tx),
			metadata: { chainHead, timestamp: Date.now() },
		},
	};
}

/**
 * @param {any} provider
 * @param {string} hashHex
 * @param {bigint} lastKnownHead
 * @param {AbortSignal | undefined} signal
 * @returns {AsyncGenerator<TransactionStreamEvent>}
 */
async function* emitTimeout(provider, hashHex, lastKnownHead, signal) {
	// The provider may be offline, so retain the last observed head.
	const chainHead = await fetchBlockNumber(provider).catch(() => lastKnownHead);
	if (signal?.aborted) return;
	yield/** @type {import('./TransactionStreamType.js').DroppedTransactionEvent} */ ({
		type: "dropped",
		hash: hexToBytes(hashHex),
		reason: "timeout",
		metadata: { chainHead, timestamp: Date.now() },
	});
}

/**
 * Track a specific transaction across pending -> confirmed / dropped / timeout.
 * @param {any} provider
 * @param {Uint8Array | string} txHash
 * @param {TrackOptions} opts
 * @returns {AsyncGenerator<TransactionStreamEvent>}
 */
async function* runTrack(provider, txHash, opts) {
	const {
		pollingInterval = DEFAULT_POLLING_INTERVAL,
		timeout = DEFAULT_TIMEOUT,
		signal,
	} = opts;
	const confirmations = Math.max(1, opts.confirmations ?? 1);
	const hashHex = typeof txHash === "string" ? txHash : bytesToHex(txHash);
	const startTime = Date.now();
	/** @type {"unknown" | "pending" | "confirmed"} */
	let lastState = "unknown";
	let lastKnownHead = 0n;

	while (!signal?.aborted) {
		if (Date.now() - startTime > timeout) {
			yield* emitTimeout(provider, hashHex, lastKnownHead, signal);
			return;
		}

		// A transient RPC error leaves the previous state in place until the next poll.
		/** @type {Awaited<ReturnType<typeof pollTrackedTx>> | undefined} */
		const step = await pollTrackedTx(
			provider,
			hashHex,
			confirmations,
			lastState,
		).catch(() => undefined);
		if (signal?.aborted) return;
		lastKnownHead = step?.chainHead ?? lastKnownHead;
		lastState = step?.nextState ?? lastState;
		if (step?.event) yield step.event;
		if (step?.done) return;

		await sleepQuiet(pollingInterval, signal);
	}
}

/**
 * Create a TransactionStream instance
 *
 * @param {TransactionStreamConstructorOptions} options
 * @returns {TransactionStreamInstance}
 */
export function TransactionStream(options) {
	const { provider } = options;
	const caps = { blockReceiptsSupported: true };

	return {
		watchPending: (opts = {}) => runWatchPending(provider, opts),
		watchConfirmed: (opts = {}) => runWatchConfirmed(provider, caps, opts),
		track: (txHash, opts = {}) => runTrack(provider, txHash, opts),
	};
}
