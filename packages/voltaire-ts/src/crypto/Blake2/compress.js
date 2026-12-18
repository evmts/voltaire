/**
 * BLAKE2b F compression function for EIP-152 precompile
 *
 * Implements the BLAKE2b compression function as specified in RFC 7693.
 * This is the low-level F function used by the EVM BLAKE2F precompile (0x09).
 *
 * Input format (213 bytes):
 * - rounds (4 bytes, big-endian)
 * - h (64 bytes, 8x u64 little-endian) - state vector
 * - m (128 bytes, 16x u64 little-endian) - message block
 * - t (16 bytes, 2x u64 little-endian) - offset counters
 * - f (1 byte) - final block flag (0 or 1)
 *
 * Output: 64 bytes (8x u64 little-endian) - updated state
 *
 * @see https://eips.ethereum.org/EIPS/eip-152
 * @see https://www.rfc-editor.org/rfc/rfc7693
 * @since 0.0.0
 */

import { blake2bRound } from "./blake2bRound.js";
import { IV, MASK_64 } from "./constants.js";
import { Blake2Error, Blake2InvalidInputLengthError } from "./errors.js";
import { readU64LE, writeU64LE } from "./u64.js";

/**
 * Read `count` little-endian u64 words from `input` starting at `offset`.
 * @param {Uint8Array} input
 * @param {number} offset
 * @param {number} count
 * @returns {bigint[]}
 */
function readU64Words(input, offset, count) {
	/** @type {bigint[]} */
	const words = new Array(count);
	for (let i = 0; i < count; i++) {
		words[i] = readU64LE(input, offset + i * 8);
	}
	return words;
}

/**
 * Initialize BLAKE2b 16-word working state from state vector, counters, and final flag.
 * @param {bigint[]} h
 * @param {Uint8Array} input
 * @param {number} finalByte
 * @returns {bigint[]}
 */
function initWorkVector(h, input, finalByte) {
	/** @type {bigint[]} */
	const v = new Array(16);
	for (let i = 0; i < 8; i++) {
		v[i] = h[i] ?? 0n;
		v[i + 8] = IV[i] ?? 0n;
	}
	v[12] = (v[12] ?? 0n) ^ readU64LE(input, 196);
	v[13] = (v[13] ?? 0n) ^ readU64LE(input, 204);
	if (finalByte === 1) {
		v[14] = ~(v[14] ?? 0n) & MASK_64;
	}
	return v;
}

/**
 * BLAKE2b F compression function (EIP-152 format)
 *
 * @param {Uint8Array} input - 213-byte input in EIP-152 format
 * @returns {Uint8Array} 64-byte output (updated state)
 * @throws {Blake2InvalidInputLengthError} If input length is not 213 bytes
 * @throws {Blake2Error} If final block flag is neither 0 nor 1
 */
export function compress(input) {
	if (input.length !== 213) {
		throw new Blake2InvalidInputLengthError(input.length);
	}
	const finalByte = input[212];
	if (finalByte !== 0 && finalByte !== 1) {
		throw new Blake2Error(
			`Invalid final block flag: expected 0 or 1, got ${finalByte}`,
			{
				code: -32003,
				context: { finalFlag: finalByte },
				docsPath: "/evm/precompiles/blake2f#input-format",
			},
		);
	}

	const rounds =
		(((input[0] ?? 0) << 24) |
			((input[1] ?? 0) << 16) |
			((input[2] ?? 0) << 8) |
			(input[3] ?? 0)) >>>
		0;

	const h = readU64Words(input, 4, 8);
	const m = readU64Words(input, 68, 16);
	const v = initWorkVector(h, input, finalByte);

	for (let round = 0; round < rounds; round++) {
		blake2bRound(v, m, round);
	}

	const output = new Uint8Array(64);
	for (let i = 0; i < 8; i++) {
		const updated = ((h[i] ?? 0n) ^ (v[i] ?? 0n) ^ (v[i + 8] ?? 0n)) & MASK_64;
		writeU64LE(output, i * 8, updated);
	}
	return output;
}

export default compress;
