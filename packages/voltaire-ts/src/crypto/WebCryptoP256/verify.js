import { fromBytes } from "../../primitives/Hex/fromBytes.js";
import { toBigInt } from "../../primitives/Hex/toBigInt.js";
import { CURVE_ORDER, SIGNATURE_COMPONENT_SIZE } from "../P256/constants.js";
import { importPublicKey } from "./importPublicKey.js";
import { toPayloadBytes } from "./toPayloadBytes.js";

/**
 * Verify a signature with Web Crypto
 *
 * Web Crypto hashes `payload` with SHA-256. Signatures with a high `s` are
 * rejected unless `lowS` is `false`.
 *
 * @see https://voltaire.tevm.sh/crypto/webcrypto-p256 for WebCryptoP256 documentation
 * @since 0.8.0
 * @param {import('./WebCryptoP256Type.js').VerifyOptions} options - Message, public key and signature
 * @returns {Promise<boolean>} True if the key signed the message
 * @throws {InvalidPublicKeyError} If the public key is not 64 bytes or not on the curve
 * @throws {InvalidFormatError} If a string payload is not valid hex
 * @example
 * ```javascript
 * import * as WebCryptoP256 from './crypto/WebCryptoP256/index.js';
 * const { privateKey, publicKey } = await WebCryptoP256.createKeyPair();
 * const payload = new TextEncoder().encode('hello');
 * const signature = await WebCryptoP256.sign({ payload, privateKey });
 * const valid = await WebCryptoP256.verify({ payload, publicKey, signature }); // true
 * ```
 */
export async function verify({ payload, publicKey, signature, lowS = true }) {
	const { r, s } = signature;
	const key = await importPublicKey(publicKey, "ECDSA", ["verify"]);
	if (
		r.length !== SIGNATURE_COMPONENT_SIZE ||
		s.length !== SIGNATURE_COMPONENT_SIZE
	) {
		return false;
	}
	if (lowS && toBigInt(fromBytes(s)) > CURVE_ORDER / 2n) return false;

	const compact = new Uint8Array(2 * SIGNATURE_COMPONENT_SIZE);
	compact.set(r, 0);
	compact.set(s, SIGNATURE_COMPONENT_SIZE);
	return globalThis.crypto.subtle.verify(
		{ name: "ECDSA", hash: "SHA-256" },
		key,
		compact,
		toPayloadBytes(payload),
	);
}
