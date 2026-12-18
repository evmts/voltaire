import { encodeHexDigits } from "../Hex/encodeHexDigits.js";

/**
 * Deduplicate access list entries (EIP-2930)
 *
 * Merges duplicate addresses and removes duplicate storage keys (including
 * duplicates within the first occurrence of an address) in O(N + K) time.
 *
 * @param {import('../BrandedAccessList.js').BrandedAccessList} list - Access list to deduplicate
 * @returns {import('../BrandedAccessList.js').BrandedAccessList} Deduplicated access list
 *
 * @example
 * ```typescript
 * const list = AccessList([
 *   { address: addr1, storageKeys: [key1] },
 *   { address: addr1, storageKeys: [key2, key1] },
 * ]);
 * const deduped = AccessList.deduplicate(list); // Static call
 * const deduped2 = list.deduplicate(); // Instance call
 * // Result: [{ address: addr1, storageKeys: [key1, key2] }]
 * ```
 */
export function deduplicate(list) {
	/** @type {Array<import('../BrandedAccessList.js').Item>} */
	const result = [];
	/** @type {Map<string, { item: import('../BrandedAccessList.js').Item; keys: Set<string> }>} */
	const byAddress = new Map();

	for (const item of list) {
		const addrKey = encodeHexDigits(item.address);
		let entry = byAddress.get(addrKey);
		if (!entry) {
			/** @type {import('../BrandedAccessList.js').Item} */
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
