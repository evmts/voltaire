import { isAtLeast } from "./isAtLeast.js";

/**
 * Check if hardfork is at least the specified version
 *
 * @this {import('./HardforkType.js').HardforkType}
 * @param {import('./HardforkType.js').HardforkType} fork - Current fork, or target with .call()
 * @param {import('./HardforkType.js').HardforkType} [target] - Fork to compare against
 * @returns {boolean} true if current >= target
 *
 * @example
 * ```typescript
 * import { CANCUN, SHANGHAI, gte } from '@tevm/voltaire/Hardfork';
 *
 * gte(CANCUN, SHANGHAI); // true
 * gte.call(CANCUN, SHANGHAI); // true
 * ```
 */
export function gte(fork, target) {
	return target === undefined ? isAtLeast(this, fork) : isAtLeast(fork, target);
}
