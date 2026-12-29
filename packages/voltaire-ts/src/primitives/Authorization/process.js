import { verify } from "./index.js";

/**
 * Process authorization and return delegation designation
 *
 * @see https://voltaire.tevm.sh/primitives/authorization for Authorization documentation
 * @param {import("./AuthorizationType.js").AuthorizationType} auth - Authorization to process
 * @returns {{authority: import("../Address/AddressType.js").AddressType, delegatedAddress: import("../Address/AddressType.js").AddressType}} Delegation designation with authority and delegated address
 * @throws {import("./errors.js").InvalidYParityError} if yParity is not 0 or 1
 * @throws {import("./errors.js").InvalidSignatureComponentError} if r or s is zero
 * @throws {import("./errors.js").InvalidSignatureRangeError} if r >= curve order
 * @throws {import("./errors.js").MalleableSignatureError} if s > N/2 (malleable signature)
 * @throws {import("../errors/index.js").InvalidSignatureError} if r or s is not 32 bytes, or public key recovery fails
 * @throws {import("../Rlp/RlpError.js").RlpEncodingError} if the address cannot be RLP encoded
 *
 * @example
 * ```javascript
 * import * as Authorization from './primitives/Authorization/index.js';
 * const auth = Authorization.sign({ chainId: 1n, address, nonce: 0n }, privateKey);
 * const { authority, delegatedAddress } = Authorization.process(auth);
 * // authority is the signer, delegatedAddress is auth.address
 * ```
 */
export function process(auth) {
	// Validate and recover authority
	const authority = verify(auth);

	return {
		authority,
		delegatedAddress: auth.address,
	};
}
