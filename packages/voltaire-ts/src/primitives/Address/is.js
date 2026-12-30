import { SIZE } from "./constants.js";

/**
 * Type guard for Address (standard form)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {unknown} value - Value to check
 * @returns {value is import('./AddressType.js').AddressType} True if value is an Address
 * @throws {never}
 *
 * @example
 * ```typescript
 * if (Address.is(value)) {
 *   const hex = Address.toHex(value);
 * }
 * ```
 */
export function is(value) {
	return value instanceof Uint8Array && value.length === SIZE;
}
