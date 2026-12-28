import { SIZE } from "./constants.js";

/**
 * Create zero address (standard form)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @returns {import('./AddressType.js').AddressType} Zero address (0x0000...0000)
 * @throws {never}
 *
 * @example
 * ```typescript
 * const zero = Address.zero();
 * ```
 */
export function zero() {
	return /** @type {import('./AddressType.js').AddressType} */ (
		new Uint8Array(SIZE)
	);
}
