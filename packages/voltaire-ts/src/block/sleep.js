import { sleep as utilsSleep } from "../utils/timeout.js";

/**
 * Sleep for specified milliseconds with optional AbortSignal cancellation
 * @param {number} ms
 * @param {AbortSignal} [signal]
 * @returns {Promise<void>}
 */
export function sleep(ms, signal) {
	return utilsSleep(ms, signal);
}
