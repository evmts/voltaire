/**
 * Locate the fields WebAuthn verifier contracts read by index.
 *
 * @param {`0x${string}`} authenticatorData
 * @param {string} clientDataJSON
 * @param {import('./WebAuthnP256Type.js').UserVerification | undefined} userVerification
 * @returns {import('./WebAuthnP256Type.js').SignMetadata}
 */
export function toMetadata(
	authenticatorData,
	clientDataJSON,
	userVerification,
) {
	return {
		authenticatorData,
		clientDataJSON,
		challengeIndex: clientDataJSON.indexOf('"challenge"'),
		typeIndex: clientDataJSON.indexOf('"type"'),
		userVerificationRequired: userVerification === "required",
	};
}
