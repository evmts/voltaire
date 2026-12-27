import { from as uintFrom } from "../Uint/from.js";
import type { Uint256Type } from "../Uint/Uint256Type.js";
import type { WeiType as BrandedWei } from "./WeiType.js";

/**
 * Convert Wei to base Uint256 type
 *
 * @see https://voltaire.tevm.sh/primitives/denomination for Denomination documentation
 * @since 0.0.0
 * @param wei - Amount in Wei
 * @returns Uint256 value in Wei
 * @throws {Error} If the value is outside the Uint256 range
 * @example
 * ```typescript
 * const wei = Wei.from(1000000000n);
 * const u256 = Wei.toU256(wei);
 * // u256 = 1000000000n (as Uint256)
 * ```
 */
export function toU256(wei: BrandedWei): Uint256Type {
	return uintFrom(wei);
}
