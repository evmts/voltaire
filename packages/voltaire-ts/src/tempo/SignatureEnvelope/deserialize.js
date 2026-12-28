import { DecodingError } from "../../primitives/errors/index.js";
import { fromBytes } from "../../primitives/Hex/fromBytes.js";
import { assertBytes } from "../codec.js";
import {
	AUTHENTICATOR_DATA_SIZE,
	P256_SIZE,
	SECP256K1_SIZE,
	TYPE_BYTE,
	WEBAUTHN_MAX_SIZE,
	WEBAUTHN_SUFFIX_SIZE,
} from "./constants.js";

/** @typedef {import('./SignatureEnvelopeType.js').PrimitiveEnvelope} PrimitiveEnvelope */

const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });

/**
 * Decode a signature from a Tempo transaction or authorization
 *
 * Supports the signature types that `SignatureEnvelopeType` lists. Configurable
 * accounts and post-quantum keys are rejected.
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @see https://tempo.com/docs/protocol/transactions/spec-tempo-transaction/
 * @since 0.8.0
 * @param {Uint8Array} bytes - Encoded signature
 * @returns {import('./SignatureEnvelopeType.js').SignatureEnvelopeType} Signature envelope
 * @throws {DecodingError} If the type is unsupported or a field is malformed
 * @throws {InvalidLengthError} If the input is not a `Uint8Array`
 * @example
 * ```javascript
 * import { SignatureEnvelope } from '@tevm/voltaire/tempo';
 * const envelope = SignatureEnvelope.deserialize(bytes);
 * ```
 */
export function deserialize(bytes) {
	assertBytes(bytes, "signature");
	const type = bytes[0];
	if (
		bytes.length === SECP256K1_SIZE ||
		(type !== TYPE_BYTE.keychainV1 && type !== TYPE_BYTE.keychainV2)
	) {
		return deserializePrimitive(bytes);
	}
	if (bytes.length < 21) throw invalid("keychain signature is truncated");
	return {
		type: "keychain",
		inner: deserializePrimitive(bytes.slice(21)),
		userAddress:
			/** @type {import('../../primitives/Address/AddressType.js').AddressType} */ (
				bytes.slice(1, 21)
			),
		version: type === TYPE_BYTE.keychainV1 ? "v1" : "v2",
	};
}

/** @param {string} reason */
function invalid(reason) {
	return new DecodingError(`Invalid signature envelope: ${reason}`, {
		code: -32602,
		docsPath: "/tempo#error-handling",
	});
}

/**
 * @param {Uint8Array} bytes
 * @returns {PrimitiveEnvelope}
 */
function deserializePrimitive(bytes) {
	if (bytes.length === SECP256K1_SIZE) {
		const v = /** @type {number} */ (bytes[64]);
		if (![0, 1, 27, 28].includes(v)) throw invalid(`unknown v ${v}`);
		return {
			type: "secp256k1",
			signature: { ...readScalars(bytes), v: v < 27 ? v + 27 : v },
		};
	}
	const data = bytes.slice(1);
	if (bytes[0] === TYPE_BYTE.p256) {
		if (data.length !== P256_SIZE) {
			throw invalid(`P256 needs ${P256_SIZE} bytes, got ${data.length}`);
		}
		const prehash = data[128];
		if (prehash !== 0 && prehash !== 1) throw invalid("prehash is not 0 or 1");
		return {
			type: "p256",
			prehash: prehash === 1,
			publicKey: data.slice(64, 128),
			signature: readScalars(data),
		};
	}
	if (bytes[0] === TYPE_BYTE.webAuthn) return deserializeWebAuthn(data);
	throw invalid(`unsupported type ${bytes[0]}`);
}

/**
 * @param {Uint8Array} data
 * @returns {PrimitiveEnvelope}
 */
function deserializeWebAuthn(data) {
	const suffix = data.length - WEBAUTHN_SUFFIX_SIZE;
	if (suffix < AUTHENTICATOR_DATA_SIZE || data.length > WEBAUTHN_MAX_SIZE) {
		throw invalid(`WebAuthn cannot have ${data.length} bytes`);
	}
	return {
		type: "webAuthn",
		metadata: {
			authenticatorData: fromBytes(data.slice(0, AUTHENTICATOR_DATA_SIZE)),
			clientDataJSON: decodeText(data.slice(AUTHENTICATOR_DATA_SIZE, suffix)),
		},
		publicKey: data.slice(suffix + 64),
		signature: readScalars(data.subarray(suffix)),
	};
}

/** @param {Uint8Array} bytes */
function decodeText(bytes) {
	try {
		return decoder.decode(bytes);
	} catch {
		throw invalid("clientDataJSON is not UTF-8");
	}
}

/**
 * @param {Uint8Array} bytes
 * @returns {import('../../crypto/P256/P256SignatureType.js').P256SignatureType}
 */
function readScalars(bytes) {
	return {
		r: /** @type {import('../../primitives/Hash/HashType.js').HashType} */ (
			bytes.slice(0, 32)
		),
		s: /** @type {import('../../primitives/Hash/HashType.js').HashType} */ (
			bytes.slice(32, 64)
		),
	};
}
