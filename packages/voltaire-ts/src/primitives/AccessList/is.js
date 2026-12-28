import { isItem } from "./isItem.js";

/**
 * Type guard: Check if value is AccessList (EIP-2930)
 *
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @param {unknown} value - Value to check
 * @returns {value is import('./AccessListType.js').BrandedAccessList} true if value is AccessList
 * @throws {never}
 *
 * @example
 * ```typescript
 * import { AccessList } from './primitives/AccessList/index.js';
 * if (AccessList.is(value)) {
 *   const cost = AccessList.gasCost(value);
 * }
 * ```
 */
export function is(value) {
	return Array.isArray(value) && value.every(isItem);
}
