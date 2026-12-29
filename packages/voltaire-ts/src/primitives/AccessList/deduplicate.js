import { encodeHexDigits } from "../Hex/encodeHexDigits.js";

/**
 * Deduplicate access list entries (EIP-2930)
 *
 * Merges duplicate addresses and removes duplicate storage keys (including
 * duplicates within the first occurrence of an address) in O(N + K) time.
 *
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @param {import('./AccessListType.js').BrandedAccessList} list - Access list to deduplicate
 * @returns {import('./AccessListType.js').BrandedAccessList} Deduplicated access list
 * @throws {never}
 *
 * @example
 * ```typescript
 * import { AccessList } from './primitives/AccessList/index.js';
 * const list = AccessList.from([
 *   { address: addr1, storageKeys: [key1] },
 *   { address: addr1, storageKeys: [key2, key1] },
 * ]);
 * const deduped = AccessList.deduplicate(list);
 * // Result: [{ address: addr1, storageKeys: [key1, key2] }]
 * ```
 */
export function deduplicate(list) {
	/** @type {Array<import('./AccessListType.js').Item>} */
	const result = [];
	/** @type {Map<string, { item: import('./AccessListType.js').Item; keys: Set<string> }>} */
	const byAddress = new Map();

	for (const item of list) {
		const addrKey = encodeHexDigits(item.address);
		let entry = byAddress.get(addrKey);
		if (!entry) {
			/** @type {import('./AccessListType.js').Item} */
			const created = {
				address: item.address,
				storageKeys: [],
			};
			entry = { item: created, keys: new Set() };
			byAddress.set(addrKey, entry);
			result.push(created);
		}

		for (const storageKey of item.storageKeys) {
			const keyHex = encodeHexDigits(storageKey);
			if (!entry.keys.has(keyHex)) {
				entry.keys.add(keyHex);
				/** @type {import('../Hash/HashType.js').HashType[]} */ (
					entry.item.storageKeys
				).push(storageKey);
			}
		}
	}

	return result;
}
