/**
 * @typedef {import('./BlockStreamType.js').BlockInclude} BlockInclude
 * @typedef {import('./BlockStreamType.js').RetryOptions} RetryOptions
 */

import { BlockStreamAbortedError } from "../stream/errors.js";
import { sleep } from "./sleep.js";

const DEFAULT_MAX_RETRIES = 3;
const DEFAULT_INITIAL_DELAY = 1000;
const DEFAULT_MAX_DELAY = 30000;

/**
 * Fetch a block by hash with optional transactions and receipts.
 * @param {*} provider - EIP-1193 provider
 * @param {string} blockHash
 * @param {BlockInclude} include
 * @param {(block: *, retryOptions?: RetryOptions, signal?: AbortSignal) => Promise<any[]>} fetchBlockReceipts
 * @param {RetryOptions} [retryOptions]
 * @param {AbortSignal} [signal]
 * @returns {Promise<any>}
 */
export async function fetchBlockByHash(
	provider,
	blockHash,
	include,
	fetchBlockReceipts,
	retryOptions,
	signal,
) {
	const maxAttempts = Math.max(
		1,
		retryOptions?.maxRetries ?? DEFAULT_MAX_RETRIES,
	);
	const initialDelay = retryOptions?.initialDelay ?? DEFAULT_INITIAL_DELAY;
	const maxDelay = retryOptions?.maxDelay ?? DEFAULT_MAX_DELAY;
	const includeTransactions = include !== "header";

	let attempt = 0;
	let delay = initialDelay;
	/** @type {Record<string, unknown> | null} */
	let block = null;

	while (true) {
		if (signal?.aborted) throw new BlockStreamAbortedError();
		try {
			block = await /** @type {any} */ (provider).request({
				method: "eth_getBlockByHash",
				params: [blockHash, includeTransactions],
			});
			if (!block) throw new Error(`Block ${blockHash} not found`);
			break;
		} catch (error) {
			if (signal?.aborted) throw new BlockStreamAbortedError();
			attempt++;
			if (attempt >= maxAttempts) throw error;
			try {
				await sleep(delay, signal);
			} catch {
				throw new BlockStreamAbortedError();
			}
			delay = Math.min(delay * 2, maxDelay);
		}
	}

	if (include === "receipts") {
		const receipts = await fetchBlockReceipts(block, retryOptions, signal);
		return { ...block, receipts };
	}
	return block;
}
