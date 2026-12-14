/**
 * Watch for new events by polling
 *
 * @module contract/watchEvents
 */

import { sleep } from "../block/sleep.js";
import { EventStreamAbortedError } from "../stream/errors.js";
import { backfillEvents } from "./backfillEvents.js";

const DEFAULT_POLLING_INTERVAL = 1000;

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
		const currentBlockHex = /** @type {string} */ (
			await provider.request(
				/** @type {*} */ ({
					method: "eth_blockNumber",
					params: [],
				}),
			)
		);
		lastBlock = BigInt(currentBlockHex);
	}

	while (true) {
		// Check abort at start of each iteration
		if (signal?.aborted) {
			throw new EventStreamAbortedError();
		}

		// Get current block
		const currentBlockHex = /** @type {string} */ (
			await provider.request(
				/** @type {*} */ ({
					method: "eth_blockNumber",
					params: [],
				}),
			)
		);
		const currentBlock = BigInt(currentBlockHex);

		// Fetch logs if new blocks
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

		await sleep(pollingInterval);
	}
}
