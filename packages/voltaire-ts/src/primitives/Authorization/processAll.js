import { process } from "./process.js";

/**
 * Process authorization list and return all delegations
 *
 * Stops at the first authorization that throws.
 *
 * @see https://voltaire.tevm.sh/primitives/authorization for Authorization documentation
 * @param {import("./AuthorizationType.js").AuthorizationType[]} authList - Authorization list
 * @returns {{authority: import("../Address/AddressType.js").AddressType, delegatedAddress: import("../Address/AddressType.js").AddressType}[]} Array of delegation designations
 * @throws {import("./errors.js").InvalidYParityError} if a yParity is not 0 or 1
 * @throws {import("./errors.js").InvalidSignatureComponentError} if an r or s is zero
 * @throws {import("./errors.js").InvalidSignatureRangeError} if an r >= curve order
 * @throws {import("./errors.js").MalleableSignatureError} if an s > N/2 (malleable signature)
 * @throws {import("../errors/index.js").InvalidSignatureError} if an r or s is not 32 bytes, or public key recovery fails
 * @throws {import("../Rlp/RlpError.js").RlpEncodingError} if an address cannot be RLP encoded
 *
 * @example
 * ```javascript
 * import * as Authorization from './primitives/Authorization/index.js';
 * const delegations = Authorization.processAll([auth1, auth2]);
 * for (const { authority, delegatedAddress } of delegations) {
 *   console.log(authority, delegatedAddress);
 * }
 * ```
 */
export function processAll(authList) {
	return authList.map((auth) => process(auth));
}
