/** Leading byte of each signature type. secp256k1 has none. */
export const TYPE_BYTE = Object.freeze({
	p256: 0x01,
	webAuthn: 0x02,
	keychainV1: 0x03,
	keychainV2: 0x04,
});

/** `r || s || v` */
export const SECP256K1_SIZE = 65;

/** `r || s || x || y || prehash` */
export const P256_SIZE = 129;

/** `r || s || x || y`, after the WebAuthn data */
export const WEBAUTHN_SUFFIX_SIZE = 128;

/** Largest WebAuthn signature the network accepts, without its type byte */
export const WEBAUTHN_MAX_SIZE = 2048;

/** Tempo rejects authenticator data with extensions, so its size is fixed. */
export const AUTHENTICATOR_DATA_SIZE = 37;
