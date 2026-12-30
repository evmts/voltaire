import { encodeHexDigits } from "../Hex/encodeHexDigits.js";
import type { PrivateKeyType } from "./PrivateKeyType.js";

/**
 * Convert PrivateKey to hex string
 *
 * @see https://voltaire.tevm.sh/primitives/private-key for PrivateKey documentation
 * @param this - Private key
 * @returns Hex string
 * @throws {never}
 *
 * @example
 * ```typescript
 * const hex = PrivateKey._toHex.call(pk);
 * ```
 */
export function toHex(this: PrivateKeyType): string {
	return `0x${encodeHexDigits(this)}`;
}
