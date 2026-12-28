import { DecodingError } from "../primitives/errors/index.js";

/**
 * Require that decoded data encodes back to the bytes it came from.
 *
 * Tempo hashes and signs re-encoded data. Reading a form that this module would
 * write differently would silently change the hash.
 *
 * @param {Uint8Array} input
 * @param {Uint8Array} encoded
 * @param {string} name
 * @returns {void}
 * @throws {DecodingError} If the bytes differ
 */
export function assertCanonical(input, encoded, name) {
	if (
		input.length === encoded.length &&
		input.every((byte, index) => byte === encoded[index])
	) {
		return;
	}
	throw new DecodingError(`Invalid ${name}: encoding is not canonical`, {
		code: -32602,
		context: { actualLength: input.length, canonicalLength: encoded.length },
		docsPath: "/tempo#error-handling",
	});
}
