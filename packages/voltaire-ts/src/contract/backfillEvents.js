/**
 * Backfill historical events within a block range
 *
 * @module contract/backfillEvents
 */

import { EventStreamAbortedError } from "../stream/errors.js";
import { fetchLogsWithRetry } from "./fetchLogsWithRetry.js";

const DEFAULT_CHUNK_SIZE = 100;
const DEFAULT_MIN_CHUNK_SIZE = 10;
const SUCCESS_STREAK_THRESHOLD = 5;
const CHUNK_INCREASE_FACTOR = 1.25;
const CHUNK_DECREASE_FACTOR = 0.5;
const MAX_SEEN_LOGS = 50_000;

/**
 * Record key in bounded FIFO dedup set so long historical backfills stay O(1) memory.
 * @param {Set<string>} seen
 * @param {string} key
 * @returns {boolean} true if already seen
 */
function markSeen(seen, key) {
	if (seen.has(key)) return true;
	seen.add(key);
	if (seen.size > MAX_SEEN_LOGS) {
		const oldest = seen.values().next().value;
		if (oldest !== undefined) seen.delete(oldest);
	}
	return false;
}

/**
 * @typedef {import('./EventStreamType.js').BackfillOptions} BackfillOptions
 * @typedef {import('../provider/TypedProvider.js').TypedProvider} TypedProvider
 */

/**
 * @typedef {object} BackfillContext
 * @property {TypedProvider} provider
 * @property {string} addressHex
 * @property {(string | null)[]} topicsHex
 * @property {(log: any) => import('./EventStreamType.js').DecodedEventLog<any>} decodeLog
 * @property {(log: any) => string} getLogKey
 */

/**
 * Validate positive safe-integer chunk sizes.
 * @param {number} chunkSize
 * @param {number} minChunkSize
 */
function validateChunkSizes(chunkSize, minChunkSize) {
	if (
		![chunkSize, minChunkSize].every((n) => Number.isSafeInteger(n) && n > 0)
	) {
		throw new RangeError("Chunk sizes must be positive safe integers");
	}
}

/**
 * Increase adaptive chunk size after enough consecutive successes.
 * @param {number} chunkSize
 * @param {number} maxChunkSize
 * @param {number} successStreak
 */
function nextChunkOnSuccess(chunkSize, maxChunkSize, successStreak) {
	if (successStreak < SUCCESS_STREAK_THRESHOLD) {
		return { chunkSize, successStreak };
	}
	return {
		chunkSize: Math.min(
			Math.floor(chunkSize * CHUNK_INCREASE_FACTOR),
			maxChunkSize,
		),
		successStreak: 0,
	};
}

/**
 * Yield deduplicated decoded logs for one backfill chunk.
 * @param {any[]} logs
 * @param {Set<string>} seen
 * @param {BackfillContext} context
 * @param {{ chainHead: bigint; fromBlock: bigint; toBlock: bigint }} metadata
 */
function* yieldUniqueLogs(logs, seen, context, metadata) {
	for (const log of logs) {
		if (markSeen(seen, context.getLogKey(log))) continue;
		yield { log: context.decodeLog(log), metadata };
	}
}

/**
 * Backfill historical events within a block range using dynamic chunking.
 *
 * @template {import('../primitives/Abi/event/EventType.js').EventType} TEvent
 * @param {BackfillContext} context
 * @param {BackfillOptions} backfillOptions
 * @param {bigint} [knownHead] Head already observed by a watcher
 * @returns {AsyncGenerator<import('./EventStreamType.js').EventStreamResult<TEvent>>}
 */
export async function* backfillEvents(context, backfillOptions, knownHead) {
	const { provider, addressHex, topicsHex } = context;
	const { fromBlock, toBlock, signal, retry } = backfillOptions;
	if (signal?.aborted) throw new EventStreamAbortedError();

	let chunkSize = backfillOptions.chunkSize ?? DEFAULT_CHUNK_SIZE;
	const minChunkSize = backfillOptions.minChunkSize ?? DEFAULT_MIN_CHUNK_SIZE;
	validateChunkSizes(chunkSize, minChunkSize);
	const maxChunkSize = Math.min(chunkSize * 2, Number.MAX_SAFE_INTEGER);
	/** @type {Set<string>} */
	const seen = new Set();
	let successStreak = 0;
	let currentFrom = fromBlock;

	const chainHead =
		knownHead ??
		BigInt(
			/** @type {string} */ (
				await provider.request({ method: "eth_blockNumber" })
			),
		);
	const fetchContext = { provider, addressHex, topicsHex };

	while (currentFrom <= toBlock) {
		if (signal?.aborted) throw new EventStreamAbortedError();
		const chunkEnd = currentFrom + BigInt(chunkSize) - 1n;
		const currentTo = chunkEnd > toBlock ? toBlock : chunkEnd;

		const { logs, shouldReduceChunk } = await fetchLogsWithRetry(
			fetchContext,
			currentFrom,
			currentTo,
			retry,
			signal,
			minChunkSize,
		);

		if (shouldReduceChunk) {
			const span = Number(currentTo - currentFrom + 1n);
			chunkSize = Math.max(
				Math.floor(span * CHUNK_DECREASE_FACTOR),
				minChunkSize,
			);
			successStreak = 0;
			continue;
		}

		const next = nextChunkOnSuccess(chunkSize, maxChunkSize, successStreak + 1);
		chunkSize = next.chunkSize;
		successStreak = next.successStreak;

		yield* yieldUniqueLogs(logs, seen, context, {
			chainHead,
			fromBlock: currentFrom,
			toBlock: currentTo,
		});
		currentFrom = currentTo + 1n;
	}
}
