import { hasEIP3855 } from "./hasEIP3855.js";

/**
 * Check if hardfork has EIP-3855
 *
 * @this {import('./HardforkType.js').HardforkType}
 * @param {import('./HardforkType.js').HardforkType} [fork] - Fork to check, supplied as `this` with .call()
 * @returns {boolean} true if PUSH0 is available
 *
 * @example
 * ```typescript
 * import { SHANGHAI, supportsPUSH0 } from '@tevm/voltaire/Hardfork';
 *
 * supportsPUSH0(SHANGHAI); // true
 * supportsPUSH0.call(SHANGHAI); // true
 * ```
 */
export function supportsPUSH0(fork) {
	return hasEIP3855(fork ?? this);
}
