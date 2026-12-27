import { from as uintFrom } from "../Uint/from.js";
import type { Uint256Type } from "../Uint/Uint256Type.js";
import type { GweiType as BrandedGwei } from "./GweiType.js";
import { toWei } from "./gwei-toWei.js";

/**
 * Convert Gwei to Uint256 (in Wei)
 *
 * Converts gwei string to wei bigint, then returns as Uint256.
 *
 * @see https://voltaire.tevm.sh/primitives/denomination for Denomination documentation
 * @since 0.0.0
 * @param gwei - Amount in Gwei (string)
 * @returns Uint256 value in Wei
 * @throws {Error} If the value has more than 9 decimal places or is outside the Uint256 range
 * @example
 * ```typescript
 * const u256_1 = Gwei.toU256(Gwei.from("5"));   // 5000000000n
 * const u256_2 = Gwei.toU256(Gwei.from("1.5")); // 1500000000n
 * ```
 */
export function toU256(gwei: BrandedGwei): Uint256Type {
	return uintFrom(toWei(gwei));
}
