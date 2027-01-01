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
export function mapBounded<T>(count: number, concurrency: number, task: (index: number, signal: AbortSignal) => Promise<T>, signal?: AbortSignal): Promise<T[]>;
//# sourceMappingURL=mapBounded.d.ts.map