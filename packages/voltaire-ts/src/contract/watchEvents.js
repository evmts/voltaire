/**
 * Watch for new events by polling
 *
 * @module contract/watchEvents
 */

import { sleep } from "../block/sleep.js";
import { EventStreamAbortedError } from "../stream/errors.js";
import { backfillEvents } from "./backfillEvents.js";

const DEFAULT_POLLING_INTERVAL = 1000;
const DEFAULT_MAX_RETRIES = 3;
const DEFAULT_INITIAL_DELAY = 1000;
const DEFAULT_MAX_DELAY = 30000;

/**
 * Sleep with abort mapped to EventStreamAbortedError.
 * @param {number} ms
 * @param {AbortSignal | undefined} signal
 */
async function sleepAbortable(ms, signal) {
	try {
		await sleep(ms, signal);
	} catch {
		throw new EventStreamAbortedError();
	}
}

/**
 * Fetch current block number with retry and abort-aware exponential backoff.
 * @param {TypedProvider} provider
 * @param {import('./EventStreamType.js').RetryOptions | undefined} retry
 * @param {AbortSignal | undefined} signal
 * @returns {Promise<bigint>}
 */
async function fetchBlockNumberWithRetry(provider, retry, signal) {
	const maxAttempts = Math.max(1, retry?.maxRetries ?? DEFAULT_MAX_RETRIES);
	let delay = retry?.initialDelay ?? DEFAULT_INITIAL_DELAY;
	const maxDelay = retry?.maxDelay ?? DEFAULT_MAX_DELAY;

	for (let attempt = 1; attempt <= maxAttempts; attempt++) {
		if (signal?.aborted) throw new EventStreamAbortedError();
		try {
			const hex = /** @type {string} */ (
				await provider.request(
					/** @type {*} */ ({ method: "eth_blockNumber", params: [] }),
				)
			);
			return BigInt(hex);
		} catch (error) {
			if (signal?.aborted) throw new EventStreamAbortedError();
			if (attempt >= maxAttempts) throw error;
			await sleepAbortable(delay, signal);
			delay = Math.min(delay * 2, maxDelay);
		}
	}
	throw new EventStreamAbortedError();
}

/**
 * @typedef {import('./EventStreamType.js').WatchOptions} WatchOptions
 * @typedef {import('../provider/TypedProvider.js').TypedProvider} TypedProvider
 */

/**
 * @typedef {object} WatchContext
 * @property {TypedProvider} provider
 * @property {string} addressHex
 * @property {(string | null)[]} topicsHex
 * @property {(log: any) => import('./EventStreamType.js').DecodedEventLog<any>} decodeLog
 * @property {(log: any) => string} getLogKey
 */

/**
 * Watch for new events by polling.
 *
 * Continuously polls for new blocks and fetches matching events.
 *
 * @template {import('../primitives/Abi/event/EventType.js').EventType} TEvent
 * @param {WatchContext} context
 * @param {WatchOptions} [watchOptions]
 * @returns {AsyncGenerator<import('./EventStreamType.js').EventStreamResult<TEvent>>}
 */
export async function* watchEvents(context, watchOptions) {
	const { provider } = context;
	const signal = watchOptions?.signal;
	const pollingInterval =
		watchOptions?.pollingInterval ?? DEFAULT_POLLING_INTERVAL;

	// Check abort immediately
	if (signal?.aborted) {
		throw new EventStreamAbortedError();
	}

	// Get starting block
	let lastBlock = watchOptions?.fromBlock;
	if (lastBlock === undefined) {
		lastBlock = await fetchBlockNumberWithRetry(
			provider,
			watchOptions?.retry,
			signal,
		);
	}

	while (true) {
		// Check abort at start of each iteration
		if (signal?.aborted) {
			throw new EventStreamAbortedError();
		}

		const currentBlock = await fetchBlockNumberWithRetry(
			provider,
			watchOptions?.retry,
			signal,
		);

		// Fetch logs if new blocks (propagate backfill errors directly)
		if (currentBlock > lastBlock) {
			yield* backfillEvents(
				context,
				{ ...watchOptions, fromBlock: lastBlock + 1n, toBlock: currentBlock },
				currentBlock,
			);
			lastBlock = currentBlock;
		}

		// Check abort before sleep
		if (signal?.aborted) {
			throw new EventStreamAbortedError();
		}

		try {
			await sleep(pollingInterval, signal);
		} catch {
			throw new EventStreamAbortedError();
		}
	}
}
