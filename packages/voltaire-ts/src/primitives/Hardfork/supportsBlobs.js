import { hasEIP4844 } from "./hasEIP4844.js";

/**
 * Check if hardfork has EIP-4844
 *
 * @this {import('./HardforkType.js').HardforkType}
 * @param {import('./HardforkType.js').HardforkType} [fork] - Fork to check, supplied as `this` with .call()
 * @returns {boolean} true if blob transactions are available
 *
 * @example
 * ```typescript
 * import { CANCUN, supportsBlobs } from '@tevm/voltaire/Hardfork';
 *
 * supportsBlobs(CANCUN); // true
 * supportsBlobs.call(CANCUN); // true
 * ```
 */
export function supportsBlobs(fork) {
	return hasEIP4844(fork ?? this);
}
