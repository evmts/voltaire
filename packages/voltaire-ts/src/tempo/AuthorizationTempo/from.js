import { assertBytes, assertUint } from "../codec.js";
import { from as fromSignature } from "../SignatureEnvelope/from.js";

/**
 * Create a Tempo authorization
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {import('./AuthorizationTempoType.js').AuthorizationTempoInput} authorization - Authorization fields
 * @param {{ signature?: import('../SignatureEnvelope/SignatureEnvelopeType.js').SignatureEnvelopeInput }} [options] - Signature to attach
 * @returns {import('./AuthorizationTempoType.js').AuthorizationTempoType} Authorization
 * @throws {InvalidFormatError} If an integer is not a bigint or the signature is malformed
 * @throws {InvalidLengthError} If the address is not 20 bytes
 * @throws {InvalidRangeError} If `chainId` exceeds 256 bits or `nonce` exceeds 64 bits
 * @example
 * ```javascript
 * import { AuthorizationTempo } from '@tevm/voltaire/tempo';
 * const authorization = AuthorizationTempo.from({ address, chainId: 4217n, nonce: 0n });
 * ```
 */
export function from(authorization, options = {}) {
	const { address, chainId, nonce } = authorization;
	assertBytes(address, "authorization address", 20);
	assertUint(chainId, "authorization chainId", 256);
	assertUint(nonce, "authorization nonce", 64);
	const signature = options.signature ?? authorization.signature;
	return {
		address,
		chainId,
		nonce,
		...(signature && { signature: fromSignature(signature) }),
	};
}
