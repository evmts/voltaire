import * as Base64 from "../Base64/index.js";
import { fromBytes } from "./fromBytes.js";

/**
 * Create Address from base64 string
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {string} b64 - Base64 encoded string
 * @returns {import('./AddressType.js').AddressType} Address
 * @throws {import('../errors/index.js').DecodingError} If b64 is not valid padded base64
 * @throws {import('./errors.js').InvalidAddressLengthError} If decoded length is not 20 bytes
 *
 * @example
 * ```typescript
 * const addr = Address.fromBase64("dC01zGY0wFMpJaO4RLyedZXyUeM=");
 * ```
 */
export function fromBase64(b64) {
	// Validate via fromBytes (ensures 20-byte length)
	return fromBytes(Base64.decode(b64));
}
