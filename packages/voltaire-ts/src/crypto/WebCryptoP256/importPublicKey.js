import { PUBLIC_KEY_SIZE } from "../P256/constants.js";
import { InvalidPublicKeyError } from "../P256/errors.js";
import { validatePublicKey } from "../P256/validatePublicKey.js";

/**
 * Validate a 64-byte public key and import it into Web Crypto.
 *
 * @param {import('../P256/P256PublicKeyType.js').P256PublicKeyType} publicKey
 * @param {"ECDSA" | "ECDH"} name
 * @param {("sign" | "verify" | "deriveKey" | "deriveBits")[]} usages
 * @returns {Promise<CryptoKey>}
 * @throws {InvalidPublicKeyError}
 */
export async function importPublicKey(publicKey, name, usages) {
	if (publicKey.length !== PUBLIC_KEY_SIZE) {
		throw new InvalidPublicKeyError(
			`Public key must be ${PUBLIC_KEY_SIZE} bytes, got ${publicKey.length}`,
		);
	}
	if (!validatePublicKey(publicKey)) {
		throw new InvalidPublicKeyError(
			"Public key is not a valid point on the P256 curve",
		);
	}
	const sec1 = new Uint8Array(1 + PUBLIC_KEY_SIZE);
	sec1[0] = 0x04;
	sec1.set(publicKey, 1);
	return globalThis.crypto.subtle.importKey(
		"raw",
		sec1,
		{ name, namedCurve: "P-256" },
		false,
		usages,
	);
}
