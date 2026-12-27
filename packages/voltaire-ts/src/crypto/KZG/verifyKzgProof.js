import {
	BYTES_PER_COMMITMENT,
	BYTES_PER_FIELD_ELEMENT,
	BYTES_PER_PROOF,
} from "./constants.js";
import { KzgError, KzgNotInitializedError } from "./errors.js";
import { getInitialized } from "./loadTrustedSetup.js";

/**
 * Validate a fixed-length Uint8Array argument for KZG proof verification.
 * @param {string} label
 * @param {string} key
 * @param {unknown} value
 * @param {number} expected
 */
function assertKzgBytes(label, key, value, expected) {
	if (!(value instanceof Uint8Array) || value.length !== expected) {
		throw new KzgError(
			`${label} must be ${expected} bytes, got ${value instanceof Uint8Array ? value.length : "not Uint8Array"}`,
			{
				code: -32602,
				context: {
					[`${key}Type`]:
						value instanceof Uint8Array ? "Uint8Array" : typeof value,
					[`${key}Length`]:
						value instanceof Uint8Array ? value.length : undefined,
					expected,
				},
				docsPath: "/crypto/kzg/verify-kzg-proof#error-handling",
			},
		);
	}
}

/**
 * Factory: Verify KZG proof
 *
 * @param {Object} deps - Crypto dependencies
 * @param {(commitment: Uint8Array, z: Uint8Array, y: Uint8Array, proof: Uint8Array) => boolean} deps.verifyKzgProof - c-kzg verifyKzgProof function
 * @returns {(commitment: Uint8Array, z: Uint8Array, y: Uint8Array, proof: Uint8Array) => boolean} Function that verifies KZG proof
 */
export function VerifyKzgProof({ verifyKzgProof: ckzgVerifyKzgProof }) {
	return function verifyKzgProof(commitment, z, y, proof) {
		if (!getInitialized()) {
			throw new KzgNotInitializedError();
		}
		assertKzgBytes(
			"Commitment",
			"commitment",
			commitment,
			BYTES_PER_COMMITMENT,
		);
		assertKzgBytes("Evaluation point", "z", z, BYTES_PER_FIELD_ELEMENT);
		assertKzgBytes("Evaluation result", "y", y, BYTES_PER_FIELD_ELEMENT);
		assertKzgBytes("Proof", "proof", proof, BYTES_PER_PROOF);
		try {
			return ckzgVerifyKzgProof(commitment, z, y, proof);
		} catch {
			// Verification failures (invalid points, cryptographic failures) return false
			return false;
		}
	};
}
