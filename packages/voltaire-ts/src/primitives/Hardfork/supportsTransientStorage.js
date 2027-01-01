import { hasEIP1153 } from "./hasEIP1153.js";

/**
 * Check if hardfork has EIP-1153
 *
 * @this {import('./HardforkType.js').HardforkType}
 * @param {import('./HardforkType.js').HardforkType} [fork] - Fork to check, supplied as `this` with .call()
 * @returns {boolean} true if TLOAD/TSTORE are available
 *
 * @example
 * ```typescript
 * import { CANCUN, supportsTransientStorage } from '@tevm/voltaire/Hardfork';
 *
 * supportsTransientStorage(CANCUN); // true
 * supportsTransientStorage.call(CANCUN); // true
 * ```
 */
export function supportsTransientStorage(fork) {
	return hasEIP1153(fork ?? this);
}
