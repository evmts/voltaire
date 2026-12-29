import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import { encode } from "../../primitives/Rlp/encode.js";
import { concatBytes, encodeUint } from "../codec.js";
import { from } from "./from.js";

const MAGIC = 0x05;

/**
 * Get the hash that the authorizing account signs
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @see https://eips.ethereum.org/EIPS/eip-7702
 * @since 0.8.0
 * @param {import('./AuthorizationTempoType.js').AuthorizationTempoInput} authorization - Authorization. Its signature is ignored.
 * @returns {import('../../primitives/Hash/HashType.js').HashType} `keccak256(0x05 || rlp([chainId, address, nonce]))`
 * @throws {InvalidFormatError} If an integer is not a bigint
 * @throws {InvalidLengthError} If the address is not 20 bytes
 * @throws {InvalidRangeError} If `chainId` exceeds 256 bits or `nonce` exceeds 64 bits
 * @example
 * ```javascript
 * import { AuthorizationTempo } from '@tevm/voltaire/tempo';
 * const payload = AuthorizationTempo.getSignPayload(authorization);
 * ```
 */
export function getSignPayload(authorization) {
	const { address, chainId, nonce } = from({
		...authorization,
		signature: undefined,
	});
	const fields = encode([encodeUint(chainId), address, encodeUint(nonce)]);
	return /** @type {import('../../primitives/Hash/HashType.js').HashType} */ (
		/** @type {Uint8Array} */ (
			keccak256(concatBytes(Uint8Array.of(MAGIC), fields))
		)
	);
}
