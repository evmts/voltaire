import {
	ADDRESS_COST,
	COLD_ACCOUNT_ACCESS_COST,
	COLD_STORAGE_ACCESS_COST,
	STORAGE_KEY_COST,
	WARM_STORAGE_ACCESS_COST,
} from "./constants.js";

/**
 * Calculate gas savings from using access list (EIP-2930)
 *
 * Compares cold access costs vs access list costs.
 *
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @param {import('./AccessListType.js').BrandedAccessList} list - Access list to calculate savings for
 * @returns {bigint} Estimated gas savings: 200 gas per address and 200 gas per storage key (0n for an empty list)
 * @throws {never}
 *
 * @example
 * ```typescript
 * import { AccessList } from './primitives/AccessList/index.js';
 * const list = AccessList.from([{ address, storageKeys: [key1] }]);
 * const savings = AccessList.gasSavings(list); // 400n
 * ```
 */
export function gasSavings(list) {
	let savings = 0n;
	for (const item of list) {
		// Save on cold account access
		savings += COLD_ACCOUNT_ACCESS_COST - ADDRESS_COST;

		// Save on cold storage access
		for (const _ of item.storageKeys) {
			savings += COLD_STORAGE_ACCESS_COST - STORAGE_KEY_COST;
		}
	}
	return savings;
}

export {
	COLD_ACCOUNT_ACCESS_COST,
	COLD_STORAGE_ACCESS_COST,
	WARM_STORAGE_ACCESS_COST,
};
