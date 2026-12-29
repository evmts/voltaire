import type { P256PublicKeyType } from "../../crypto/P256/P256PublicKeyType.js";
import type { P256SignatureType } from "../../crypto/P256/P256SignatureType.js";
import type { Secp256k1SignatureType } from "../../crypto/Secp256k1/SignatureType.js";
import type { SignMetadata } from "../../crypto/WebAuthnP256/WebAuthnP256Type.js";
import type { AddressType } from "../../primitives/Address/AddressType.js";

export type Secp256k1Envelope = {
	type: "secp256k1";
	signature: Secp256k1SignatureType;
};

export type P256Envelope = {
	type: "p256";
	/**
	 * Whether the key signed `SHA-256(payload)` instead of the payload. True for
	 * Web Crypto keys, which always hash.
	 */
	prehash: boolean;
	/** 64-byte `x || y` public key. */
	publicKey: P256PublicKeyType;
	signature: P256SignatureType;
};

export type WebAuthnEnvelope = {
	type: "webAuthn";
	/** What the authenticator signed. `WebAuthnP256.sign` returns it. */
	metadata: Pick<SignMetadata, "authenticatorData" | "clientDataJSON">;
	/** 64-byte `x || y` public key. */
	publicKey: P256PublicKeyType;
	signature: P256SignatureType;
};

/** Signature by one key. */
export type PrimitiveEnvelope =
	| Secp256k1Envelope
	| P256Envelope
	| WebAuthnEnvelope;

/** Signature by an access key, on behalf of the account that authorized it. */
export type KeychainEnvelope = {
	type: "keychain";
	/** Signature by the access key. */
	inner: PrimitiveEnvelope;
	/** Account the access key acts for. */
	userAddress: AddressType;
	/**
	 * In `v2`, the access key signs a payload that commits to `userAddress`. The
	 * network no longer accepts `v1`.
	 */
	version: "v1" | "v2";
};

/** Signature on a Tempo transaction or authorization. */
export type SignatureEnvelopeType = PrimitiveEnvelope | KeychainEnvelope;

/** Value that `SignatureEnvelope.from` accepts. */
export type SignatureEnvelopeInput =
	| Uint8Array
	| Secp256k1SignatureType
	| SignatureEnvelopeType
	| Omit<Secp256k1Envelope, "type">
	| (Omit<P256Envelope, "type" | "prehash"> & { prehash?: boolean })
	| Omit<WebAuthnEnvelope, "type">
	| (Omit<KeychainEnvelope, "type" | "version"> & {
			version?: "v1" | "v2";
	  });
