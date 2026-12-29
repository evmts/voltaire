import { gasSavings } from "./gasSavings.js";

/**
 * Check if access list provides net gas savings (EIP-2930)
 *
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @param {import('./AccessListType.js').BrandedAccessList} list - Access list to check
 * @returns {boolean} true if access list saves gas overall
 * @throws {never}
 *
 * @example
 * ```typescript
 * import { AccessList } from './primitives/AccessList/index.js';
 * const list = AccessList.from([{ address, storageKeys: [key1] }]);
 * if (AccessList.hasSavings(list)) {
 *   // Use the access list in transaction
 * }
 * ```
 */
export function hasSavings(list) {
	return gasSavings(list) > 0n;
}
