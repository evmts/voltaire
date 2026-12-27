import { hash } from "../../crypto/Keccak256/hash.js";
import {
	Keccak256Base,
	Keccak256Word,
} from "../../primitives/GasConstants/constants.js";
import { consumeGas } from "../Frame/consumeGas.js";
import { memoryExpansionCost } from "../Frame/memoryExpansionCost.js";
import { popStack } from "../Frame/popStack.js";
import { pushStack } from "../Frame/pushStack.js";
import { readMemory } from "../Frame/readMemory.js";

const EMPTY_KECCAK256 =
	0xc5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470n;

/**
 * SHA3 opcode (0x20) - Compute Keccak-256 hash
 *
 * Pops offset and length from stack, reads data from memory,
 * computes Keccak-256 hash, and pushes the 32-byte result.
 * Gas cost: 30 (base) + 6 * ceil(length / 32) + memory expansion.
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function sha3(frame) {
	const offsetResult = popStack(frame);
	if (offsetResult.error) return offsetResult.error;
	const lengthResult = popStack(frame);
	if (lengthResult.error) return lengthResult.error;

	const offset = offsetResult.value;
	const length = lengthResult.value;

	if (length === 0n) {
		const gasErr = consumeGas(frame, Keccak256Base);
		if (gasErr) return gasErr;
		const pushErr = pushStack(frame, EMPTY_KECCAK256);
		if (pushErr) return pushErr;
		frame.pc += 1;
		return null;
	}

	if (offset > Number.MAX_SAFE_INTEGER || length > Number.MAX_SAFE_INTEGER) {
		return { type: "OutOfBounds" };
	}

	const off = Number(offset);
	const len = Number(length);
	const endBytes = off + len;
	if (endBytes > Number.MAX_SAFE_INTEGER) return { type: "OutOfBounds" };

	const wordCount = BigInt(Math.ceil(len / 32));
	const totalGas =
		Keccak256Base +
		Keccak256Word * wordCount +
		memoryExpansionCost(frame, endBytes);
	const gasErr = consumeGas(frame, totalGas);
	if (gasErr) return gasErr;

	const alignedSize = Math.ceil(endBytes / 32) * 32;
	if (alignedSize > frame.memorySize) frame.memorySize = alignedSize;

	const data = new Uint8Array(len);
	for (let i = 0; i < len; i++) {
		data[i] = readMemory(frame, off + i);
	}

	const hashBytes = hash(data);
	let hashValue = 0n;
	for (let i = 0; i < 32; i++) {
		hashValue =
			(hashValue << 8n) | BigInt(/** @type {number} */ (hashBytes[i]));
	}

	const pushErr = pushStack(frame, hashValue);
	if (pushErr) return pushErr;
	frame.pc += 1;
	return null;
}
