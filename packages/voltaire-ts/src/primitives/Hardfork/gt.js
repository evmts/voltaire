import { isAfter } from "./isAfter.js";

/**
 * Check if hardfork is after the specified version
 *
 * @this {import('./HardforkType.js').HardforkType}
 * @param {import('./HardforkType.js').HardforkType} fork - Current fork, or target with .call()
 * @param {import('./HardforkType.js').HardforkType} [target] - Fork to compare against
 * @returns {boolean} true if current > target
 *
 * @example
 * ```typescript
 * import { CANCUN, SHANGHAI, gt } from '@tevm/voltaire/Hardfork';
 *
 * gt(CANCUN, SHANGHAI); // true
 * gt.call(CANCUN, SHANGHAI); // true
 * ```
 */
export function gt(fork, target) {
	return target === undefined ? isAfter(this, fork) : isAfter(fork, target);
}
