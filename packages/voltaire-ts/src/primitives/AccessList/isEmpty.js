/**
 * Check if access list is empty (EIP-2930)
 *
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @param {import('./AccessListType.js').BrandedAccessList} list - Access list to check
 * @returns {boolean} true if empty
 * @throws {never}
 *
 * @example
 * ```typescript
 * import { AccessList } from './primitives/AccessList/index.js';
 * const list = AccessList.from([]);
 * if (AccessList.isEmpty(list)) {
 *   console.log('No access list entries');
 * }
 * ```
 */
export function isEmpty(list) {
	return list.length === 0;
}
