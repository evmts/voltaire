/**
 * WebAuthnP256 - register and sign with P-256 passkeys and security keys
 *
 * @see https://voltaire.tevm.sh/crypto/webauthn-p256
 * @module
 */
export { createCredential } from "./createCredential.js";
export {
	CreateCredentialError,
	InvalidAttestationError,
	SignCredentialError,
} from "./errors.js";
export { getAuthenticatorData } from "./getAuthenticatorData.js";
export { getClientDataJSON } from "./getClientDataJSON.js";
export { getCredentialCreationOptions } from "./getCredentialCreationOptions.js";
export { getCredentialRequestOptions } from "./getCredentialRequestOptions.js";
export { getSignPayload } from "./getSignPayload.js";
export { sign } from "./sign.js";
export { verify } from "./verify.js";
export type {
	AssertionCredential,
	AttestationCredential,
	AuthenticatorSelection,
	CreateCredentialOptions,
	CredentialAssertionRequest,
	CredentialCreationRequest,
	CredentialDescriptor,
	GetAuthenticatorDataOptions,
	GetClientDataJSONOptions,
	GetCredentialCreationOptions,
	GetCredentialRequestOptions,
	GetSignPayloadOptions,
	P256Credential,
	PlatformCredential,
	SignMetadata,
	SignOptions,
	SignPayload,
	SignResult,
	UserVerification,
	VerifyOptions,
} from "./WebAuthnP256Type.js";
