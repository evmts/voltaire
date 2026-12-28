import { InvalidFormatError, InvalidLengthError } from "../errors/index.js";
import { isItem } from "./isItem.js";

/**
 * Validate access list structure (EIP-2930)
 *
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @param {import('./AccessListType.js').BrandedAccessList} list - Access list to validate
 * @returns {void} Nothing. The function returns normally when the list is valid
 * @throws {InvalidFormatError} If list is not an array, or an item does not have a 20-byte address and an array of 32-byte storage keys
 *
 * @example
 * ```typescript
 * import { AccessList } from './primitives/AccessList/index.js';
 * try {
 *   AccessList.assertValid(list);
 *   console.log('Valid access list');
 * } catch (err) {
 *   console.error('Invalid:', err.message);
 * }
 * ```
 */
export function assertValid(list) {
	if (!Array.isArray(list)) {
		throw new InvalidFormatError("Access list must be an array", {
			code: "ACCESS_LIST_INVALID_FORMAT",
			value: list,
			expected: "array",
			docsPath: "/primitives/access-list",
		});
	}

	for (const item of list) {
		if (!isItem(item)) {
			throw new InvalidFormatError("Invalid access list item", {
				code: "ACCESS_LIST_INVALID_ITEM",
				value: item,
				expected: "{ address: Uint8Array, storageKeys: Uint8Array[] }",
				docsPath: "/primitives/access-list",
			});
		}

		// Validate address
		if (!(item.address instanceof Uint8Array) || item.address.length !== 20) {
			throw new InvalidLengthError("Invalid address in access list", {
				code: "ACCESS_LIST_INVALID_ADDRESS_LENGTH",
				value: item.address,
				expected: "20 bytes",
				context: { actualLength: item.address?.length },
				docsPath: "/primitives/access-list",
			});
		}

		// Validate storage keys
		for (const key of item.storageKeys) {
			if (!(key instanceof Uint8Array) || key.length !== 32) {
				throw new InvalidLengthError("Invalid storage key in access list", {
					code: "ACCESS_LIST_INVALID_STORAGE_KEY_LENGTH",
					value: key,
					expected: "32 bytes",
					context: { actualLength: key?.length },
					docsPath: "/primitives/access-list",
				});
			}
		}
	}
}
