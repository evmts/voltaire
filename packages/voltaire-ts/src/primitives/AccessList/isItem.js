/**
 * Type guard: Check if value is AccessListItem (EIP-2930)
 *
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @param {unknown} value - Value to check
 * @returns {value is import('./AccessListType.js').Item} true if value is AccessListItem
 * @throws {never}
 *
 * @example
 * ```typescript
 * import { AccessList } from './primitives/AccessList/index.js';
 * if (AccessList.isItem(value)) {
 *   console.log(value.address, value.storageKeys);
 * }
 * ```
 */
export function isItem(value) {
	if (typeof value !== "object" || value === null) return false;
	/** @type {any} */
	const item = value;
	return (
		item.address instanceof Uint8Array &&
		item.address.length === 20 &&
		Array.isArray(item.storageKeys) &&
		item.storageKeys.every(
			/** @param {any} key */
			(key) => key instanceof Uint8Array && key.length === 32,
		)
	);
}
