/**
 * Compare two addresses for equality (byte-by-byte)
 *
 * @param {import('../Address/AddressType.js').AddressType} a
 * @param {import('../Address/AddressType.js').AddressType} b
 * @returns {boolean}
 */
function addressEquals(a, b) {
	if (a.length !== b.length) return false;
	for (let i = 0; i < a.length; i++) {
		if (a[i] !== b[i]) return false;
	}
	return true;
}

/**
 * Get the storage keys for an address (EIP-2930)
 *
 * Returns the keys of the first entry that matches the address. If the list
 * has more than one entry for the address, call `deduplicate` first.
 *
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @param {import('./AccessListType.js').BrandedAccessList} list - Access list to search
 * @param {import('../Address/AddressType.js').AddressType} address - Address to get keys for
 * @returns {readonly import('../Hash/HashType.js').HashType[] | undefined} Array of storage keys, or undefined if address not found
 * @throws {never}
 *
 * @example
 * ```typescript
 * import { AccessList } from './primitives/AccessList/index.js';
 * const list = AccessList.from([{ address, storageKeys: [key1, key2] }]);
 * const keys = AccessList.keysFor(list, address);
 * if (keys) {
 *   console.log(`Found ${keys.length} storage keys`);
 * }
 * ```
 */
export function keysFor(list, address) {
	for (const item of list) {
		if (addressEquals(item.address, address)) {
			return item.storageKeys;
		}
	}
	return undefined;
}
