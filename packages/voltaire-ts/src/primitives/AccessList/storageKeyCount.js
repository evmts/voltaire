/**
 * Count total storage keys across all addresses (EIP-2930)
 *
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @param {import('./AccessListType.js').BrandedAccessList} list - Access list to count
 * @returns {number} Total number of storage keys
 * @throws {never}
 *
 * @example
 * ```typescript
 * import { AccessList } from './primitives/AccessList/index.js';
 * const list = AccessList.from([{ address, storageKeys: [key1, key2] }]);
 * const keyCount = AccessList.storageKeyCount(list); // 2
 * ```
 */
export function storageKeyCount(list) {
	let count = 0;
	for (const item of list) {
		count += item.storageKeys.length;
	}
	return count;
}
