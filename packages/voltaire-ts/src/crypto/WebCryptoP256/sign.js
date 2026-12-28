import { p256 } from "@noble/curves/nist.js";
import { Hash } from "../../primitives/Hash/index.js";
import { SIGNATURE_COMPONENT_SIZE } from "../P256/constants.js";
import { assertPrivateKey } from "./assertPrivateKey.js";
import { toPayloadBytes } from "./toPayloadBytes.js";

/**
 * Sign a message with a Web Crypto private key
 *
 * Web Crypto hashes `payload` with SHA-256, so pass the message and not its
 * hash. The signature verifies with `P256.verify` over `SHA256.hash(payload)`.
 * Web Crypto can return either `s` or `n - s`; the result is always the low
 * form, which contracts that reject malleable signatures require.
 *
 * @see https://voltaire.tevm.sh/crypto/webcrypto-p256 for WebCryptoP256 documentation
 * @since 0.8.0
 * @param {import('./WebCryptoP256Type.js').SignOptions} options - Message and private key
 * @returns {Promise<import('../P256/P256SignatureType.js').P256SignatureType>} Low-s ECDSA signature
 * @throws {InvalidPrivateKeyAlgorithmError} If the private key is not a P-256 ECDSA key
 * @throws {InvalidFormatError} If a string payload is not valid hex
 * @example
 * ```javascript
 * import * as WebCryptoP256 from './crypto/WebCryptoP256/index.js';
 * const { privateKey } = await WebCryptoP256.createKeyPair();
 * const signature = await WebCryptoP256.sign({ payload: '0xdeadbeef', privateKey });
 * ```
 */
export async function sign({ payload, privateKey }) {
	assertPrivateKey(privateKey, "ECDSA", "WebCryptoP256.createKeyPair");
	const compact = new Uint8Array(
		await globalThis.crypto.subtle.sign(
			{ name: "ECDSA", hash: "SHA-256" },
			privateKey,
			toPayloadBytes(payload),
		),
	);
	const signature = p256.Signature.fromBytes(compact, "compact");
	const low = signature.hasHighS()
		? new p256.Signature(signature.r, p256.Point.Fn.neg(signature.s))
		: signature;
	const bytes = low.toBytes("compact");
	return {
		r: Hash.from(bytes.slice(0, SIGNATURE_COMPONENT_SIZE)),
		s: Hash.from(bytes.slice(SIGNATURE_COMPONENT_SIZE)),
	};
}
