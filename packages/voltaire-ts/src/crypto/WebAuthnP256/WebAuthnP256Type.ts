import type { HexType } from "../../primitives/Hex/HexType.js";
import type { P256PublicKeyType } from "../P256/P256PublicKeyType.js";
import type { P256SignatureType } from "../P256/P256SignatureType.js";

type HexInput = HexType | `0x${string}`;

// Structural versions of the WebAuthn DOM types, so callers do not need the
// TypeScript `dom` library. Each is assignable to the DOM type of the same name.

/** User verification requirement. */
export type UserVerification = "required" | "preferred" | "discouraged";

/** Credential reference in a request. */
export type CredentialDescriptor = {
	id: Uint8Array<ArrayBuffer>;
	type: "public-key";
};

/** Which authenticators may respond. */
export type AuthenticatorSelection = {
	authenticatorAttachment?: "platform" | "cross-platform";
	requireResidentKey?: boolean;
	residentKey?: "discouraged" | "preferred" | "required";
	userVerification?: UserVerification;
};

/** Argument of `navigator.credentials.create`. */
export type CredentialCreationRequest = {
	publicKey: {
		attestation: "none" | "indirect" | "direct" | "enterprise";
		authenticatorSelection: AuthenticatorSelection;
		challenge: Uint8Array<ArrayBuffer>;
		excludeCredentials?: CredentialDescriptor[];
		extensions?: Record<string, unknown>;
		pubKeyCredParams: { alg: number; type: "public-key" }[];
		rp: { id: string; name: string };
		timeout?: number;
		user: { displayName: string; id: Uint8Array<ArrayBuffer>; name: string };
	};
};

/** Argument of `navigator.credentials.get`. */
export type CredentialAssertionRequest = {
	publicKey: {
		allowCredentials?: CredentialDescriptor[];
		challenge: Uint8Array<ArrayBuffer>;
		extensions?: Record<string, unknown>;
		rpId: string;
		timeout?: number;
		userVerification: UserVerification;
	};
};

/** What `navigator.credentials` resolves to. */
export type PlatformCredential = { readonly id: string; readonly type: string };

/** `PublicKeyCredential` returned by registration. */
export type AttestationCredential = PlatformCredential & {
	readonly rawId: ArrayBuffer;
	readonly response: {
		readonly attestationObject: ArrayBuffer;
		readonly clientDataJSON: ArrayBuffer;
	};
};

/** `PublicKeyCredential` returned by an assertion. */
export type AssertionCredential = PlatformCredential & {
	readonly rawId: ArrayBuffer;
	readonly response: {
		readonly authenticatorData: ArrayBuffer;
		readonly clientDataJSON: ArrayBuffer;
		readonly signature: ArrayBuffer;
		readonly userHandle: ArrayBuffer | null;
	};
};

/** Browser globals this module reads. */
export type BrowserGlobals = {
	document: { title: string };
	location: { hostname: string; origin: string };
	navigator: {
		credentials: {
			create(
				options: CredentialCreationRequest,
			): Promise<PlatformCredential | null>;
			get(
				options: CredentialAssertionRequest,
			): Promise<PlatformCredential | null>;
		};
	};
};

/**
 * P256 credential created by an authenticator.
 */
export type P256Credential = {
	/** Base64url credential ID. Pass it to `sign` as `credentialId`. */
	id: string;
	/** 64-byte `x || y` public key. Store it: assertions do not repeat it. */
	publicKey: P256PublicKeyType;
	/** Credential the platform returned. */
	raw: AttestationCredential;
};

/**
 * Data the authenticator signed, in the form WebAuthn verifier contracts take.
 */
export type SignMetadata = {
	/** Authenticator data as hex. */
	authenticatorData: `0x${string}`;
	/** Client data exactly as the browser serialized it. */
	clientDataJSON: string;
	/** Index of `"challenge"` in `clientDataJSON`. */
	challengeIndex: number;
	/** Index of `"type"` in `clientDataJSON`. */
	typeIndex: number;
	/** Whether the request required user verification. */
	userVerificationRequired: boolean;
};

export type GetCredentialCreationOptions = {
	/** Attestation conveyance. @default "none" */
	attestation?:
		| CredentialCreationRequest["publicKey"]["attestation"]
		| undefined;
	/**
	 * Which authenticators may respond. User verification is required unless you
	 * set `userVerification`. When you omit this option, a discoverable credential
	 * is preferred.
	 */
	authenticatorSelection?: AuthenticatorSelection | undefined;
	/**
	 * Registration challenge. Random by default. Supply a server-issued one when
	 * a server checks the attestation.
	 */
	challenge?: Uint8Array | HexInput | undefined;
	/** IDs of credentials the user already has, to prevent a second registration. */
	excludeCredentialIds?: readonly string[] | undefined;
	/** WebAuthn extension inputs. */
	extensions?: Record<string, unknown> | undefined;
	/** Relying party. Defaults to the page's host name and title. */
	rp?: { id: string; name: string } | undefined;
	/** Milliseconds to wait for the user. */
	timeout?: number | undefined;
	/** Account the credential belongs to. */
	user: {
		/** Account name, such as an email address. */
		name: string;
		/** Name shown in the prompt. Defaults to `name`. */
		displayName?: string | undefined;
		/**
		 * Opaque account ID, at most 64 bytes. Defaults to the Keccak-256 hash of
		 * `name`, so registering the same name again replaces the passkey.
		 */
		id?: Uint8Array | undefined;
	};
};

export type CreateCredentialOptions = GetCredentialCreationOptions & {
	/** Replaces `navigator.credentials.create`, for example on React Native. */
	createFn?:
		| ((
				options: CredentialCreationRequest,
		  ) => Promise<PlatformCredential | null>)
		| undefined;
};

export type GetCredentialRequestOptions = {
	/** Data to sign, such as a user operation hash. */
	challenge: Uint8Array | HexInput;
	/** Credential ID or IDs to accept. Omit to let the user pick a passkey. */
	credentialId?: string | readonly string[] | undefined;
	/** WebAuthn extension inputs. */
	extensions?: Record<string, unknown> | undefined;
	/** Relying party ID. Defaults to the page's host name. */
	rpId?: string | undefined;
	/** Milliseconds to wait for the user. */
	timeout?: number | undefined;
	/** User verification requirement. @default "required" */
	userVerification?: UserVerification | undefined;
};

export type SignOptions = GetCredentialRequestOptions & {
	/** Replaces `navigator.credentials.get`, for example on React Native. */
	getFn?:
		| ((
				options: CredentialAssertionRequest,
		  ) => Promise<PlatformCredential | null>)
		| undefined;
};

export type SignResult = {
	/** Base64url ID of the credential that signed. */
	id: string;
	/** Signed data. */
	metadata: SignMetadata;
	/** Low-s ECDSA signature. */
	signature: P256SignatureType;
	/** Credential the platform returned. */
	raw: AssertionCredential;
};

export type GetAuthenticatorDataOptions = {
	/** Relying party ID. Defaults to the page's host name. */
	rpId?: string | undefined;
	/** Flag bits. Defaults to user present and user verified (`0x05`). */
	flag?: number | undefined;
	/** Signature counter. @default 0 */
	signCount?: number | undefined;
};

export type GetClientDataJSONOptions = {
	/** Challenge to embed. */
	challenge: Uint8Array | HexInput;
	/** Whether the caller is a cross-origin iframe. @default false */
	crossOrigin?: boolean | undefined;
	/** Extra members. They replace a standard member of the same name. */
	extraClientData?: Record<string, unknown> | undefined;
	/** Page origin. Defaults to the current page's. */
	origin?: string | undefined;
	/** Ceremony type. @default "webauthn.get" */
	type?: "webauthn.create" | "webauthn.get" | undefined;
};

export type GetSignPayloadOptions = GetAuthenticatorDataOptions &
	Omit<GetClientDataJSONOptions, "type"> & {
		/** User verification requirement recorded in the metadata. @default "required" */
		userVerification?: UserVerification | undefined;
	};

export type SignPayload = {
	/** Metadata to pass to `verify`. */
	metadata: SignMetadata;
	/**
	 * `authenticatorData || SHA-256(clientDataJSON)`. ECDSA signs the SHA-256
	 * hash of these bytes.
	 */
	payload: Uint8Array;
};

export type VerifyOptions = {
	/** Challenge the verifier issued. */
	challenge: Uint8Array | HexInput;
	/** Data the authenticator signed. */
	metadata: Pick<SignMetadata, "authenticatorData" | "clientDataJSON">;
	/** 64-byte public key stored at registration. */
	publicKey: P256PublicKeyType;
	/** Signature to check. */
	signature: P256SignatureType;
	/** Accepted page origin or origins. Not checked when omitted. */
	origin?: string | readonly string[] | undefined;
	/** Expected relying party ID. Not checked when omitted. */
	rpId?: string | undefined;
	/** Whether to require the user-verified flag. @default "required" */
	userVerification?: UserVerification | undefined;
};
