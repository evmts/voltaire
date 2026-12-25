/**
 * BlockStream Factory
 *
 * Creates BlockStream instances for streaming blocks over JSON-RPC with
 * reorg detection and handling.
 *
 * @module block/BlockStream
 */

import {
	BlockStreamAbortedError,
	UnrecoverableReorgError,
} from "../stream/errors.js";
import { fetchBlock as fetchBlockImpl, fetchHeadNumber } from "./fetchBlock.js";
import { fetchBlockByHash as fetchBlockByHashImpl } from "./fetchBlockByHash.js";
import { createFetchBlockReceipts } from "./fetchBlockReceipts.js";
import { isBlockRangeTooLargeError } from "./isBlockRangeTooLargeError.js";
import { mapBounded } from "./mapBounded.js";
import { reconcileBlock } from "./reconcile.js";
import { sleep } from "./sleep.js";
import { toLightBlock } from "./toLightBlock.js";
import { validateChunkSizes } from "./validateChunkSizes.js";

/**
 * @typedef {import('./BlockStreamType.js').BlockStreamConstructorOptions} BlockStreamConstructorOptions
 * @typedef {import('./BlockStreamType.js').BlockStream} BlockStreamInstance
 * @typedef {import('./BlockStreamType.js').LightBlock} LightBlock
 * @typedef {import('./BlockStreamType.js').BlockInclude} BlockInclude
 */

const DEFAULT_CHUNK_SIZE = 100;
const DEFAULT_MIN_CHUNK_SIZE = 10;
const DEFAULT_POLLING_INTERVAL = 1000;
const DEFAULT_MAX_QUEUED_BLOCKS = 50;
const SUCCESS_STREAK_THRESHOLD = 5;
const CHUNK_INCREASE_FACTOR = 1.25;
const CHUNK_DECREASE_FACTOR = 0.5;
const BLOCK_FETCH_CONCURRENCY = 8;

/**
 * Fetch current chain head via eth_blockNumber.
 * @param {*} provider
 * @param {AbortSignal | undefined} signal
 * @returns {Promise<bigint>}
 */
async function getCurrentBlockNumber(provider, signal) {
	if (signal?.aborted) throw new BlockStreamAbortedError();
	const result = await /** @type {any} */ (provider).request({
		method: "eth_blockNumber",
		params: [],
	});
	return BigInt(result);
}

/**
 * Fetch an inclusive range of blocks with bounded concurrency while preserving order.
 * @param {bigint} fromBlock
 * @param {bigint} toBlock
 * @param {(num: bigint, signal: AbortSignal) => Promise<any>} fetchOne
 * @param {AbortSignal | undefined} signal
 * @returns {Promise<any[]>}
 */
function fetchRangeBounded(fromBlock, toBlock, fetchOne, signal) {
	return mapBounded(
		Math.max(0, Number(toBlock - fromBlock + 1n)),
		BLOCK_FETCH_CONCURRENCY,
		(offset, readSignal) => fetchOne(fromBlock + BigInt(offset), readSignal),
		signal,
	);
}

/**
 * Sleep for polling interval, throwing BlockStreamAbortedError if aborted.
 * @param {number} ms
 * @param {AbortSignal} [signal]
 */
async function sleepOrAbort(ms, signal) {
	if (signal?.aborted) throw new BlockStreamAbortedError();
	try {
		await sleep(ms, signal);
	} catch {
		throw new BlockStreamAbortedError();
	}
}

/**
 * Compute next adaptive chunk size after a streak of successful range fetches.
 * @param {number} chunkSize
 * @param {number} maxChunkSize
 * @param {number} successStreak
 */
function adaptChunkSizeUp(chunkSize, maxChunkSize, successStreak) {
	if (successStreak < SUCCESS_STREAK_THRESHOLD) {
		return { chunkSize, successStreak };
	}
	return {
		chunkSize: Math.min(
			Math.max(chunkSize + 1, Math.floor(chunkSize * CHUNK_INCREASE_FACTOR)),
			maxChunkSize,
		),
		successStreak: 0,
	};
}

/**
 * Compute reduced chunk size on range-too-large error, or rethrow.
 * @param {unknown} error
 * @param {number} chunkSize
 * @param {number} minChunkSize
 * @param {AbortSignal} [signal]
 * @returns {number}
 */
function nextChunkSizeOnBackfillError(error, chunkSize, minChunkSize, signal) {
	if (signal?.aborted) throw new BlockStreamAbortedError();
	if (!isBlockRangeTooLargeError(error) || chunkSize <= minChunkSize) {
		throw error;
	}
	return Math.max(Math.floor(chunkSize * CHUNK_DECREASE_FACTOR), minChunkSize);
}

/**
 * Backfill historical blocks within a range using dynamic chunking.
 * @template {BlockInclude} TInclude
 * @param {*} provider
 * @param {(block: *, retry?: any, signal?: AbortSignal) => Promise<any[]>} fetchBlockReceipts
 * @param {import('./BlockStreamType.js').BackfillOptions<TInclude>} backfillOptions
 * @returns {AsyncGenerator<import('./BlockStreamType.js').BlocksEvent<TInclude>>}
 */
async function* runBackfill(provider, fetchBlockReceipts, backfillOptions) {
	const { fromBlock, toBlock, signal, retry } = backfillOptions;
	const include = backfillOptions.include ?? "header";
	let chunkSize = backfillOptions.chunkSize ?? DEFAULT_CHUNK_SIZE;
	const minChunkSize = backfillOptions.minChunkSize ?? DEFAULT_MIN_CHUNK_SIZE;
	validateChunkSizes(chunkSize, minChunkSize);
	const maxChunkSize = Math.min(chunkSize * 2, Number.MAX_SAFE_INTEGER);
	let successStreak = 0;
	let currentFrom = fromBlock;

	const chainHead = await fetchHeadNumber(provider, retry, signal);
	const fetchOne = (
		/** @type {bigint} */ num,
		/** @type {AbortSignal | undefined} */ readSignal = signal,
	) =>
		fetchBlockImpl(
			provider,
			num,
			include,
			fetchBlockReceipts,
			retry,
			readSignal,
		);

	while (currentFrom <= toBlock) {
		if (signal?.aborted) throw new BlockStreamAbortedError();
		const chunkEnd = currentFrom + BigInt(chunkSize) - 1n;
		const currentTo = chunkEnd > toBlock ? toBlock : chunkEnd;

		try {
			const blocks = await fetchRangeBounded(
				currentFrom,
				currentTo,
				fetchOne,
				signal,
			);
			const next = adaptChunkSizeUp(chunkSize, maxChunkSize, successStreak + 1);
			chunkSize = next.chunkSize;
			successStreak = next.successStreak;
			yield/** @type {import('./BlockStreamType.js').BlocksEvent<TInclude>} */ ({
				type: "blocks",
				blocks,
				metadata: { chainHead },
			});
			currentFrom = currentTo + 1n;
		} catch (error) {
			chunkSize = nextChunkSizeOnBackfillError(
				error,
				chunkSize,
				minChunkSize,
				signal,
			);
			successStreak = 0;
		}
	}
}

/**
 * Poll one watch cycle and yield reconciled block or reorg events.
 * @param {*} provider
 * @param {(num: bigint) => Promise<any>} fetchOne
 * @param {{ unfinalizedBlocks: LightBlock[] }} state
 * @param {*} helpers
 * @param {number} maxQueuedBlocks
 * @param {AbortSignal} [signal]
 */
async function* pollWatchTick(
	provider,
	fetchOne,
	state,
	helpers,
	maxQueuedBlocks,
	signal,
) {
	try {
		const currentBlockNumber = await getCurrentBlockNumber(provider, signal);
		const latestBlock = await fetchOne(currentBlockNumber);
		yield* reconcileBlock(state, latestBlock, currentBlockNumber, helpers, {
			maxQueuedBlocks,
			signal,
		});
	} catch (error) {
		if (signal?.aborted || error instanceof BlockStreamAbortedError) {
			throw new BlockStreamAbortedError();
		}
		if (error instanceof UnrecoverableReorgError) throw error;
	}
}

/**
 * Watch for new blocks and chain reorganizations via polling.
 * @template {BlockInclude} TInclude
 * @param {*} provider
 * @param {(block: *, retry?: any, signal?: AbortSignal) => Promise<any[]>} fetchBlockReceipts
 * @param {import('./BlockStreamType.js').WatchOptions<TInclude> | undefined} watchOptions
 * @returns {AsyncGenerator<import('./BlockStreamType.js').BlockStreamEvent<TInclude>>}
 */
async function* runWatch(provider, fetchBlockReceipts, watchOptions) {
	const signal = watchOptions?.signal;
	const pollingInterval =
		watchOptions?.pollingInterval ?? DEFAULT_POLLING_INTERVAL;
	const maxQueuedBlocks =
		watchOptions?.maxQueuedBlocks ?? DEFAULT_MAX_QUEUED_BLOCKS;
	const retry = watchOptions?.retry;
	const include = watchOptions?.include ?? "header";

	if (signal?.aborted) throw new BlockStreamAbortedError();

	/** @type {{ unfinalizedBlocks: LightBlock[] }} */
	const state = { unfinalizedBlocks: [] };
	const fetchOne = (
		/** @type {bigint} */ num,
		/** @type {AbortSignal | undefined} */ readSignal = signal,
	) =>
		fetchBlockImpl(
			provider,
			num,
			include,
			fetchBlockReceipts,
			retry,
			readSignal,
		);
	const helpers = {
		fetchBlocksInRange: (
			/** @type {bigint} */ from,
			/** @type {bigint} */ to,
		) => fetchRangeBounded(from, to, fetchOne, signal),
		fetchParent: (/** @type {string} */ hash) =>
			fetchBlockByHashImpl(
				provider,
				hash,
				include,
				fetchBlockReceipts,
				retry,
				signal,
			),
	};

	let chainHead = await fetchHeadNumber(provider, retry, signal);
	const startBlock = watchOptions?.fromBlock ?? chainHead;
	while (chainHead < startBlock) {
		await sleepOrAbort(pollingInterval, signal);
		chainHead = await fetchHeadNumber(provider, retry, signal);
	}
	const initialBlock = await fetchOne(startBlock);
	state.unfinalizedBlocks.push(toLightBlock(initialBlock));

	yield/** @type {import('./BlockStreamType.js').BlocksEvent<TInclude>} */ ({
		type: "blocks",
		blocks: [initialBlock],
		metadata: { chainHead },
	});

	while (true) {
		if (signal?.aborted) throw new BlockStreamAbortedError();
		yield* pollWatchTick(
			provider,
			fetchOne,
			state,
			helpers,
			maxQueuedBlocks,
			signal,
		);
		await sleepOrAbort(pollingInterval, signal);
	}
}

/**
 * Create a BlockStream for streaming blocks with reorg support.
 *
 * @param {BlockStreamConstructorOptions} options
 * @returns {BlockStreamInstance}
 */
export function BlockStream(options) {
	const { provider } = options;
	const fetchBlockReceipts = createFetchBlockReceipts(provider);

	return /** @type {BlockStreamInstance} */ ({
		/**
		 * @template {BlockInclude} TInclude
		 * @param {import('./BlockStreamType.js').BackfillOptions<TInclude>} backfillOptions
		 */
		backfill: (backfillOptions) =>
			runBackfill(provider, fetchBlockReceipts, backfillOptions),
		/**
		 * @template {BlockInclude} TInclude
		 * @param {import('./BlockStreamType.js').WatchOptions<TInclude>} [watchOptions]
		 */
		watch: (watchOptions) =>
			runWatch(provider, fetchBlockReceipts, watchOptions),
	});
}
