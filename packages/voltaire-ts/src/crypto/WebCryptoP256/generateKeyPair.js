/**
 * Generate a P256 key pair for one Web Crypto algorithm.
 *
 * @param {"ECDSA" | "ECDH"} name
 * @param {("sign" | "verify" | "deriveKey" | "deriveBits")[]} usages
 * @param {boolean} extractable
 * @returns {Promise<import('./WebCryptoP256Type.js').WebCryptoP256KeyPair>}
 */
export async function generateKeyPair(name, usages, extractable) {
	const { privateKey, publicKey } = /** @type {CryptoKeyPair} */ (
		await globalThis.crypto.subtle.generateKey(
			{ name, namedCurve: "P-256" },
			extractable,
			usages,
		)
	);
	// "raw" is SEC1 uncompressed: 0x04 || x || y.
	const sec1 = await globalThis.crypto.subtle.exportKey("raw", publicKey);
	return { privateKey, publicKey: new Uint8Array(sec1).slice(1) };
}
