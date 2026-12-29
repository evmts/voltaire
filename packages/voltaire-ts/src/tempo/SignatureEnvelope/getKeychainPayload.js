import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import { assertBytes, concatBytes } from "../codec.js";
import { TYPE_BYTE } from "./constants.js";

/**
 * Bind a sign payload to the account an access key acts for.
 *
 * @param {Uint8Array} payload
 * @param {Uint8Array} userAddress
 * @returns {import('../../primitives/Hash/HashType.js').HashType}
 */
export function getKeychainPayload(payload, userAddress) {
	assertBytes(userAddress, "userAddress", 20);
	return /** @type {import('../../primitives/Hash/HashType.js').HashType} */ (
		/** @type {Uint8Array} */ (
			keccak256(
				concatBytes(Uint8Array.of(TYPE_BYTE.keychainV2), payload, userAddress),
			)
		)
	);
}
