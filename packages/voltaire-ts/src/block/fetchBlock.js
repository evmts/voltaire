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
 * Normalize retry parameters.
 * @param {RetryOptions} [retryOptions]
 */
function resolveRetryConfig(retryOptions) {
	return {
		maxAttempts: Math.max(1, retryOptions?.maxRetries ?? DEFAULT_MAX_RETRIES),
		initialDelay: retryOptions?.initialDelay ?? DEFAULT_INITIAL_DELAY,
		maxDelay: retryOptions?.maxDelay ?? DEFAULT_MAX_DELAY,
	};
}

/**
 * Fetch a block record with exponential backoff and abort handling.
 * @param {() => Promise<Record<string, unknown> | null>} requestBlock
 * @param {string} notFoundMessage
 * @param {RetryOptions} [retryOptions]
 * @param {AbortSignal} [signal]
 * @returns {Promise<Record<string, unknown>>}
 */
async function requestBlockWithRetry(
	requestBlock,
	notFoundMessage,
	retryOptions,
	signal,
) {
	const { maxAttempts, initialDelay, maxDelay } =
		resolveRetryConfig(retryOptions);
	let delay = initialDelay;

	for (let attempt = 1; attempt <= maxAttempts; attempt++) {
		if (signal?.aborted) throw new BlockStreamAbortedError();
		try {
			const block = await requestBlock();
			if (!block) throw new Error(notFoundMessage);
			return block;
		} catch (error) {
			if (signal?.aborted) throw new BlockStreamAbortedError();
			if (attempt >= maxAttempts) throw error;
			await sleepAbortable(delay, signal);
			delay = Math.min(delay * 2, maxDelay);
		}
	}
	throw new Error(notFoundMessage);
}

/**
 * Fetch a block by number with optional transactions and receipts.
 * Block fetch and receipt fetch retry independently to avoid O(maxRetries^2) amplification.
 * @param {*} provider - EIP-1193 provider
 * @param {bigint} blockNumber
 * @param {BlockInclude} include
 * @param {(block: *, retryOptions?: RetryOptions, signal?: AbortSignal) => Promise<any[]>} fetchBlockReceipts
 * @param {RetryOptions} [retryOptions]
 * @param {AbortSignal} [signal]
 * @returns {Promise<any>}
 */
export async function fetchBlock(
	provider,
	blockNumber,
	include,
	fetchBlockReceipts,
	retryOptions,
	signal,
) {
	const includeTransactions = include !== "header";
	const block = await requestBlockWithRetry(
		() =>
			/** @type {any} */ (provider).request({
				method: "eth_getBlockByNumber",
				params: [`0x${blockNumber.toString(16)}`, includeTransactions],
			}),
		`Block ${blockNumber} not found`,
		retryOptions,
		signal,
	);

	if (include === "receipts") {
		const receipts = await fetchBlockReceipts(block, retryOptions, signal);
		return { ...block, receipts };
	}
	return block;
}
