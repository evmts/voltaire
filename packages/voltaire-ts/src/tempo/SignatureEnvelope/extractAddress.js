import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import { FromPublicKey } from "../../primitives/Address/fromPublicKey.js";
import { extractPublicKey } from "./extractPublicKey.js";

const fromPublicKey = FromPublicKey({ keccak256 });

/**
 * Get the address of the key that made a signature
 *
 * Like `extractPublicKey`, this does not verify P256 and WebAuthn signatures.
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {{ payload: import('../../primitives/Hash/HashType.js').HashType, root?: boolean, signature: import('./SignatureEnvelopeType.js').SignatureEnvelopeType }} options - Sign payload and signature. Set `root` to get the account behind a keychain signature instead of the access key.
 * @returns {import('../../primitives/Address/AddressType.js').AddressType} Address of the signer
 * @throws {InvalidSignatureError} If secp256k1 recovery fails
 * @example
 * ```javascript
 * import { SignatureEnvelope } from '@tevm/voltaire/tempo';
 * const sender = SignatureEnvelope.extractAddress({ payload, root: true, signature });
 * ```
 */
export function extractAddress({ payload, root = false, signature }) {
	if (root && signature.type === "keychain") return signature.userAddress;
	return fromPublicKey(extractPublicKey({ payload, signature }));
}
