import type { HexType } from "../../primitives/Hex/HexType.js";
import type { P256PublicKeyType } from "../P256/P256PublicKeyType.js";
import type { P256SignatureType } from "../P256/P256SignatureType.js";

/**
 * P256 key pair whose private key is held by the platform's Web Crypto store.
 */
export type WebCryptoP256KeyPair = {
	/** Private key handle. Its bytes are only readable when created `extractable`. */
	privateKey: CryptoKey;
	/** 64-byte `x || y` public key, the format every `P256` function accepts. */
	publicKey: P256PublicKeyType;
};

export type CreateKeyPairOptions = {
	/**
	 * Allow `crypto.subtle.exportKey` to read the private key.
	 * @default false
	 */
	extractable?: boolean | undefined;
};

export type GetSharedSecretOptions = {
	/** ECDH private key from `createKeyPairECDH`. */
	privateKey: CryptoKey;
	/** The other party's 64-byte public key. */
	publicKey: P256PublicKeyType;
};

export type SignOptions = {
	/** Message to sign. Web Crypto hashes it with SHA-256. */
	payload: Uint8Array | HexType | `0x${string}`;
	/** ECDSA private key from `createKeyPair`. */
	privateKey: CryptoKey;
};

export type VerifyOptions = {
	/** Message that was signed. Web Crypto hashes it with SHA-256. */
	payload: Uint8Array | HexType | `0x${string}`;
	/** Signer's 64-byte public key. */
	publicKey: P256PublicKeyType;
	/** Signature to check. */
	signature: P256SignatureType;
	/**
	 * Reject signatures whose `s` is above half the curve order.
	 * @default true
	 */
	lowS?: boolean | undefined;
};
