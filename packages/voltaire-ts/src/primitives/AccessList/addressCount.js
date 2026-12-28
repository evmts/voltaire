/**
 * Count total addresses in access list (EIP-2930)
 *
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @param {import('./AccessListType.js').BrandedAccessList} list - Access list to count
 * @returns {number} Number of entries. An address that appears in two entries counts twice
 * @throws {never}
 *
 * @example
 * ```typescript
 * import { AccessList } from './primitives/AccessList/index.js';
 * const list = AccessList.from([{ address, storageKeys: [] }]);
 * const count = AccessList.addressCount(list); // 1
 * ```
 */
export function addressCount(list) {
	return list.length;
}
