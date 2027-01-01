import { isAtLeast } from "./isAtLeast.js";

/**
 * Check if hardfork is less than or equal to target
 *
 * @this {import('./HardforkType.js').HardforkType}
 * @param {import('./HardforkType.js').HardforkType} fork - Current fork, or target with .call()
 * @param {import('./HardforkType.js').HardforkType} [target] - Fork to compare against
 * @returns {boolean} true if current <= target
 *
 * @example
 * ```typescript
 * import { SHANGHAI, CANCUN, lte } from '@tevm/voltaire/Hardfork';
 *
 * lte(SHANGHAI, CANCUN); // true
 * lte.call(SHANGHAI, CANCUN); // true
 * ```
 */
export function lte(fork, target) {
	return target === undefined ? isAtLeast(fork, this) : isAtLeast(target, fork);
}
