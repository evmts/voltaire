import { isBefore } from "./isBefore.js";

/**
 * Check if hardfork is before the specified version
 *
 * @this {import('./HardforkType.js').HardforkType}
 * @param {import('./HardforkType.js').HardforkType} fork - Current fork, or target with .call()
 * @param {import('./HardforkType.js').HardforkType} [target] - Fork to compare against
 * @returns {boolean} true if current < target
 *
 * @example
 * ```typescript
 * import { BERLIN, LONDON, lt } from '@tevm/voltaire/Hardfork';
 *
 * lt(BERLIN, LONDON); // true
 * lt.call(BERLIN, LONDON); // true
 * ```
 */
export function lt(fork, target) {
	return target === undefined ? isBefore(this, fork) : isBefore(fork, target);
}
