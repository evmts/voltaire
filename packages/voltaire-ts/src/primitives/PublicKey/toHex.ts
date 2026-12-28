import { encodeHexDigits } from "../Hex/encodeHexDigits.js";
import type { PublicKeyType } from "./PublicKeyType.js";

/**
 * Convert PublicKey to hex string
 *
 * @see https://voltaire.tevm.sh/primitives/public-key for PublicKey documentation
 * @param this - Public key
 * @returns Hex string
 * @throws {never}
 *
 * @example
 * ```typescript
 * const hex = PublicKey._toHex.call(pk);
 * ```
 */
export function toHex(this: PublicKeyType): string {
	return `0x${encodeHexDigits(this)}`;
}
