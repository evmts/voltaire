/**
 * Bounded parallel reads
 *
 * @module block/mapBounded
 */

import { BlockStreamAbortedError } from "../stream/errors.js";

/**
 * Run a task for every index with bounded concurrency and keep result order.
 *
 * The first failure aborts the signal that the tasks receive. Without it the
 * other workers would keep reading next to whatever the caller retries.
 *
 * @template T
 * @param {number} count
 * @param {number} concurrency
 * @param {(index: number, signal: AbortSignal) => Promise<T>} task
 * @param {AbortSignal} [signal]
 * @returns {Promise<T[]>}
 */
export async function mapBounded(count, concurrency, task, signal) {
	/** @type {T[]} */
	const results = new Array(count);
	const group = new AbortController();
	const abortGroup = () => group.abort();
	if (signal?.aborted) abortGroup();
	signal?.addEventListener("abort", abortGroup, { once: true });
	let next = 0;

	const worker = async () => {
		while (next < count) {
			if (group.signal.aborted) throw new BlockStreamAbortedError();
			const index = next++;
			results[index] = await task(index, group.signal);
		}
	};

	try {
		await Promise.all(
			Array.from({ length: Math.min(concurrency, count) }, worker),
		);
		return results;
	} finally {
		abortGroup();
		signal?.removeEventListener("abort", abortGroup);
	}
}
