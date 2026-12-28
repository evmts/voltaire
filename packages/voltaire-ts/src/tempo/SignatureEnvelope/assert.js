import {
	InvalidFormatError,
	InvalidLengthError,
} from "../../primitives/errors/index.js";
import { assertBytes } from "../codec.js";
import {
	AUTHENTICATOR_DATA_SIZE,
	WEBAUTHN_MAX_SIZE,
	WEBAUTHN_SUFFIX_SIZE,
} from "./constants.js";
import { encodeWebAuthnData } from "./encodeWebAuthnData.js";

/**
 * Require a well-formed signature envelope
 *
 * Checks the shape only. It does not verify the signature.
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {import('./SignatureEnvelopeType.js').SignatureEnvelopeType} envelope - Signature envelope
 * @returns {void}
 * @throws {InvalidFormatError} If the type, version or recovery value is unknown
 * @throws {InvalidLengthError} If a field has the wrong size
 * @example
 * ```javascript
 * import { SignatureEnvelope } from '@tevm/voltaire/tempo';
 * SignatureEnvelope.assert({ type: 'secp256k1', signature });
 * ```
 */
export function assert(envelope) {
	switch (envelope.type) {
		case "secp256k1":
			assertScalars(envelope.signature);
			if (![0, 1, 27, 28].includes(envelope.signature.v)) {
				throw invalid("v", envelope.signature.v, "0, 1, 27 or 28");
			}
			return;
		case "p256":
			assertScalars(envelope.signature);
			assertBytes(envelope.publicKey, "publicKey", 64);
			if (typeof envelope.prehash !== "boolean") {
				throw invalid("prehash", envelope.prehash, "a boolean");
			}
			return;
		case "webAuthn":
			assertScalars(envelope.signature);
			assertBytes(envelope.publicKey, "publicKey", 64);
			return assertMetadata(envelope.metadata);
		case "keychain":
			return assertKeychain(envelope);
		default:
			throw invalid(
				"signature type",
				/** @type {{ type?: unknown }} */ (envelope).type,
				"secp256k1, p256, webAuthn or keychain",
			);
	}
}

/**
 * @param {string} name
 * @param {unknown} value
 * @param {string} expected
 */
function invalid(name, value, expected) {
	return new InvalidFormatError(`Invalid ${name}: ${String(value)}`, {
		code: -32602,
		value,
		expected,
		docsPath: "/tempo#error-handling",
	});
}

/** @param {{ r: Uint8Array, s: Uint8Array }} signature */
function assertScalars(signature) {
	assertBytes(signature?.r, "signature r", 32);
	assertBytes(signature?.s, "signature s", 32);
}

/** @param {import('./SignatureEnvelopeType.js').WebAuthnEnvelope["metadata"]} metadata */
function assertMetadata(metadata) {
	const hexDigits = AUTHENTICATOR_DATA_SIZE * 2;
	if (
		!new RegExp(`^0x[0-9a-fA-F]{${hexDigits}}$`).test(
			metadata?.authenticatorData,
		)
	) {
		throw invalid(
			"authenticatorData",
			metadata?.authenticatorData,
			`${AUTHENTICATOR_DATA_SIZE} bytes of hex`,
		);
	}
	const { clientDataJSON } = metadata;
	// UTF-8 cannot represent half of a surrogate pair.
	if (
		typeof clientDataJSON !== "string" ||
		/\p{Surrogate}/u.test(clientDataJSON)
	) {
		throw invalid("clientDataJSON", clientDataJSON, "well-formed text");
	}
	const size = encodeWebAuthnData(metadata).length + WEBAUTHN_SUFFIX_SIZE;
	if (size > WEBAUTHN_MAX_SIZE) {
		throw new InvalidLengthError(`Invalid WebAuthn signature: ${size} bytes`, {
			code: -32602,
			value: size,
			expected: `at most ${WEBAUTHN_MAX_SIZE} bytes`,
			docsPath: "/tempo#error-handling",
		});
	}
}

/** @param {import('./SignatureEnvelopeType.js').KeychainEnvelope} envelope */
function assertKeychain({ inner, userAddress, version }) {
	assertBytes(userAddress, "userAddress", 20);
	if (version !== "v1" && version !== "v2") {
		throw invalid("keychain version", version, "v1 or v2");
	}
	if (/** @type {{ type?: unknown }} */ (inner)?.type === "keychain") {
		throw invalid("inner signature", "keychain", "a signature by one key");
	}
	assert(inner);
}
