/**
 * @typedef {import('./BlockStreamType.js').RetryOptions} RetryOptions
 */

import { BlockStreamAbortedError } from "../stream/errors.js";
import { mapBounded } from "./mapBounded.js";
import { sleep } from "./sleep.js";

const DEFAULT_MAX_RETRIES = 3;
const DEFAULT_INITIAL_DELAY = 1000;
const DEFAULT_MAX_DELAY = 30000;
const RECEIPT_CONCURRENCY = 8;

/**
 * Detect JSON-RPC -32601 or unsupported-method errors across both Error and plain RpcError objects.
 * @param {unknown} error
 * @returns {boolean}
 */
function isUnsupportedMethodError(error) {
	if (error && typeof error === "object") {
		const code = /** @type {{ code?: unknown }} */ (error).code;
		if (code === -32601) return true;
		const message = /** @type {{ message?: unknown }} */ (error).message;
		if (typeof message === "string") {
			const lower = message.toLowerCase();
			if (
				lower.includes("method not found") ||
				lower.includes("not supported") ||
				lower.includes("unknown method") ||
				lower.includes("does not exist")
			) {
				return true;
			}
		}
	}
	return false;
}

/**
 * Check that a receipt is for this transaction in this block. After a reorg
 * the node can return the receipt from the block that now holds it.
 * @param {any} receipt
 * @param {string} txHash
 * @param {string} blockHash
 */
function matchesTransaction(receipt, txHash, blockHash) {
	return (
		typeof receipt?.transactionHash === "string" &&
		receipt.transactionHash.toLowerCase() === txHash.toLowerCase() &&
		(typeof receipt.blockHash !== "string" ||
			receipt.blockHash.toLowerCase() === blockHash.toLowerCase())
	);
}

/**
 * Fetch a single transaction receipt with retry and abort-aware backoff.
 * @param {*} provider
 * @param {string} txHash
 * @param {string} blockHash
 * @param {number} maxAttempts
 * @param {number} initialDelay
 * @param {number} maxDelay
 * @param {AbortSignal | undefined} signal
 * @returns {Promise<any>}
 */
async function fetchSingleReceipt(
	provider,
	txHash,
	blockHash,
	maxAttempts,
	initialDelay,
	maxDelay,
	signal,
) {
	let attempt = 0;
	let delay = initialDelay;
	while (true) {
		if (signal?.aborted) throw new BlockStreamAbortedError();
		try {
			const receipt = await /** @type {any} */ (provider).request({
				method: "eth_getTransactionReceipt",
				params: [txHash],
			});
			// A null receipt means the node has not indexed it yet, so retry it.
			if (!receipt) throw new Error(`Receipt ${txHash} not found`);
			if (!matchesTransaction(receipt, txHash, blockHash)) {
				throw new Error(
					`Receipt does not match transaction ${txHash} in block ${blockHash}`,
				);
			}
			return receipt;
		} catch (error) {
			if (signal?.aborted) throw new BlockStreamAbortedError();
			attempt++;
			if (attempt >= maxAttempts) throw error;
			await sleepAbortable(delay, signal);
			delay = Math.min(delay * 2, maxDelay);
		}
	}
}

/**
 * Fallback: fetch receipts individually with bounded concurrency to prevent 429 storms.
 * @param {*} provider
 * @param {any[]} transactions
 * @param {string} blockHash
 * @param {number} maxAttempts
 * @param {number} initialDelay
 * @param {number} maxDelay
 * @param {AbortSignal | undefined} signal
 * @returns {Promise<any[]>}
 */
function fetchReceiptsFallback(
	provider,
	transactions,
	blockHash,
	maxAttempts,
	initialDelay,
	maxDelay,
	signal,
) {
	return mapBounded(
		transactions.length,
		RECEIPT_CONCURRENCY,
		(index, readSignal) => {
			const tx = transactions[index];
			return fetchSingleReceipt(
				provider,
				typeof tx === "string" ? tx : tx.hash,
				blockHash,
				maxAttempts,
				initialDelay,
				maxDelay,
				readSignal,
			);
		},
		signal,
	);
}

/**
 * Sleep with AbortSignal mapped to BlockStreamAbortedError.
 * @param {number} ms
 * @param {AbortSignal} [signal]
 */
async function sleepAbortable(ms, signal) {
	try {
		await sleep(ms, signal);
	} catch {
		throw new BlockStreamAbortedError();
	}
}

/**
 * Attempt eth_getBlockReceipts with retries.
 *
 * Returns null when the method is unsupported, and undefined when the node
 * supports it but has no receipts for this block.
 * @param {*} provider
 * @param {string} blockHash
 * @param {number} maxAttempts
 * @param {number} initialDelay
 * @param {number} maxDelay
 * @param {AbortSignal} [signal]
 * @returns {Promise<any[] | null | undefined>}
 */
async function tryFetchBlockReceiptsRpc(
	provider,
	blockHash,
	maxAttempts,
	initialDelay,
	maxDelay,
	signal,
) {
	let delay = initialDelay;
	for (let attempt = 1; attempt <= maxAttempts; attempt++) {
		if (signal?.aborted) throw new BlockStreamAbortedError();
		try {
			const receipts = await /** @type {any} */ (provider).request({
				method: "eth_getBlockReceipts",
				params: [blockHash],
			});
			return receipts ?? undefined;
		} catch (error) {
			if (signal?.aborted) throw new BlockStreamAbortedError();
			if (isUnsupportedMethodError(error)) return null;
			if (attempt >= maxAttempts) throw error;
			await sleepAbortable(delay, signal);
			delay = Math.min(delay * 2, maxDelay);
		}
	}
	return null;
}

/**
 * Create a fetchBlockReceipts function with memoized eth_getBlockReceipts support state
 * @param {*} provider - EIP-1193 provider
 * @returns {(block: *, retryOptions?: RetryOptions, signal?: AbortSignal) => Promise<any[]>}
 */
export function createFetchBlockReceipts(provider) {
	let isBlockReceiptsSupported = true;

	/**
	 * Fetch receipts for a block with fallback to bounded-concurrency per-tx fetching.
	 * @param {*} block
	 * @param {RetryOptions} [retryOptions]
	 * @param {AbortSignal} [signal]
	 * @returns {Promise<any[]>}
	 */
	async function fetchBlockReceipts(block, retryOptions, signal) {
		const maxAttempts = Math.max(
			1,
			retryOptions?.maxRetries ?? DEFAULT_MAX_RETRIES,
		);
		const initialDelay = retryOptions?.initialDelay ?? DEFAULT_INITIAL_DELAY;
		const maxDelay = retryOptions?.maxDelay ?? DEFAULT_MAX_DELAY;

		/** @type {any[]} */
		const transactions = block.body?.transactions ?? block.transactions ?? [];
		if (isBlockReceiptsSupported) {
			const rpcReceipts = await tryFetchBlockReceiptsRpc(
				provider,
				block.hash,
				maxAttempts,
				initialDelay,
				maxDelay,
				signal,
			);
			// A partial or misordered batch is unusable for this block only.
			if (
				Array.isArray(rpcReceipts) &&
				rpcReceipts.length === transactions.length &&
				transactions.every((tx, index) =>
					matchesTransaction(
						rpcReceipts[index],
						typeof tx === "string" ? tx : tx.hash,
						block.hash,
					),
				)
			) {
				return rpcReceipts;
			}
			if (rpcReceipts === null) isBlockReceiptsSupported = false;
		}

		return fetchReceiptsFallback(
			provider,
			transactions,
			block.hash,
			maxAttempts,
			initialDelay,
			maxDelay,
			signal,
		);
	}

	return fetchBlockReceipts;
}
