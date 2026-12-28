import { InvalidPrivateKeyAlgorithmError } from "./errors.js";

/**
 * Reject a `CryptoKey` that was made for another algorithm or curve.
 *
 * @param {CryptoKey} privateKey
 * @param {"ECDSA" | "ECDH"} name
 * @param {string} creator - Function that makes a suitable key
 * @returns {void}
 * @throws {InvalidPrivateKeyAlgorithmError}
 */
export function assertPrivateKey(privateKey, name, creator) {
	const algorithm = /** @type {{ name: string, namedCurve?: string }} */ (
		privateKey.algorithm
	);
	if (algorithm.name === name && algorithm.namedCurve === "P-256") return;
	throw new InvalidPrivateKeyAlgorithmError(
		`Expected a P-256 ${name} private key. Create one with ${creator}.`,
		{
			context: { name: algorithm.name, namedCurve: algorithm.namedCurve },
		},
	);
}
