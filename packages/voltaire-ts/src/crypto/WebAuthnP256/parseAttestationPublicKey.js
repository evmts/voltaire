import { PUBLIC_KEY_SIZE } from "../P256/constants.js";
import { validatePublicKey } from "../P256/validatePublicKey.js";
import { decodeCbor } from "./decodeCbor.js";
import { InvalidAttestationError } from "./errors.js";

// Authenticator data: rpIdHash (32), flags (1), signCount (4), AAGUID (16),
// credential ID length (2), credential ID, COSE key.
const FLAGS_OFFSET = 32;
const FLAG_ATTESTED_CREDENTIAL = 0x40;
const CREDENTIAL_ID_LENGTH_OFFSET = 53;
const CREDENTIAL_ID_OFFSET = 55;

// COSE_Key labels and values for ES256 (RFC 9053 section 7.1.1).
const COSE = { kty: 1, alg: 3, crv: -1, x: -2, y: -3 };
const KTY_EC2 = 2;
const ALG_ES256 = -7;
const CRV_P256 = 1;

/**
 * Read the credential public key out of an attestation object.
 *
 * `AuthenticatorAttestationResponse.getPublicKey()` returns the same key, but
 * some passkey providers do not implement it. The attestation object is always
 * present.
 *
 * @param {Uint8Array} attestationObject
 * @returns {import('../P256/P256PublicKeyType.js').P256PublicKeyType} 64-byte public key
 * @throws {InvalidAttestationError} If the data is malformed or holds another key type
 */
export function parseAttestationPublicKey(attestationObject) {
	const attestation = decodeCbor(attestationObject).value;
	const authData =
		attestation instanceof Map ? attestation.get("authData") : undefined;
	if (!(authData instanceof Uint8Array)) {
		throw new InvalidAttestationError("Attestation object has no authData");
	}
	if (
		authData.length < CREDENTIAL_ID_OFFSET ||
		(Number(authData[FLAGS_OFFSET]) & FLAG_ATTESTED_CREDENTIAL) === 0
	) {
		throw new InvalidAttestationError(
			"Authenticator data has no attested credential",
		);
	}
	const credentialIdLength = new DataView(
		authData.buffer,
		authData.byteOffset,
	).getUint16(CREDENTIAL_ID_LENGTH_OFFSET);
	const key = decodeCbor(
		authData,
		CREDENTIAL_ID_OFFSET + credentialIdLength,
	).value;
	return coseToPublicKey(key);
}

/**
 * @param {unknown} key
 * @returns {Uint8Array}
 */
function coseToPublicKey(key) {
	if (
		!(key instanceof Map) ||
		key.get(COSE.kty) !== KTY_EC2 ||
		key.get(COSE.alg) !== ALG_ES256 ||
		key.get(COSE.crv) !== CRV_P256
	) {
		throw new InvalidAttestationError("Credential key is not an ES256 key");
	}
	const x = key.get(COSE.x);
	const y = key.get(COSE.y);
	if (
		!(x instanceof Uint8Array && x.length === PUBLIC_KEY_SIZE / 2) ||
		!(y instanceof Uint8Array && y.length === PUBLIC_KEY_SIZE / 2)
	) {
		throw new InvalidAttestationError("Credential key has invalid coordinates");
	}
	const publicKey = new Uint8Array(PUBLIC_KEY_SIZE);
	publicKey.set(x, 0);
	publicKey.set(y, x.length);
	if (!validatePublicKey(publicKey)) {
		throw new InvalidAttestationError(
			"Credential key is not a point on the P256 curve",
		);
	}
	return publicKey;
}
