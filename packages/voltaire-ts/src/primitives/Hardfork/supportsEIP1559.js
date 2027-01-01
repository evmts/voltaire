import { hasEIP1559 } from "./hasEIP1559.js";

/**
 * Check if hardfork has EIP-1559
 *
 * @this {import('./HardforkType.js').HardforkType}
 * @param {import('./HardforkType.js').HardforkType} [fork] - Fork to check, supplied as `this` with .call()
 * @returns {boolean} true if EIP-1559 is active
 *
 * @example
 * ```typescript
 * import { LONDON, supportsEIP1559 } from '@tevm/voltaire/Hardfork';
 *
 * supportsEIP1559(LONDON); // true
 * supportsEIP1559.call(LONDON); // true
 * ```
 */
export function supportsEIP1559(fork) {
	return hasEIP1559(fork ?? this);
}
