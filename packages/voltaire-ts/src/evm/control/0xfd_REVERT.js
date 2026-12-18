import { BYZANTIUM, isAtLeast } from "../../primitives/Hardfork/index.js";
import { consumeGas } from "../Frame/consumeGas.js";
import { memoryExpansionCost } from "../Frame/memoryExpansionCost.js";
import { popStack } from "../Frame/popStack.js";
import { readMemory } from "../Frame/readMemory.js";

/**
 * Calculate word count from bytes
 * @param {number} bytes - Byte count
 * @returns {number} Word count
 */
function wordCount(bytes) {
	return Math.ceil(bytes / 32);
}

/**
 * Calculate word-aligned size
 * @param {number} bytes - Byte count
 * @returns {number} Word-aligned size
 */
function wordAlignedSize(bytes) {
	const words = wordCount(bytes);
	return words * 32;
}

/**
 * REVERT opcode (0xfd) - Halt execution and revert state changes (EIP-140, Byzantium+)
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if operation fails
 */
export function handler_0xfd_REVERT(frame) {
	if (frame.hardfork && !isAtLeast(frame.hardfork, BYZANTIUM)) {
		return { type: "InvalidOpcode" };
	}

	const offsetResult = popStack(frame);
	if (offsetResult.error) return offsetResult.error;
	const lengthResult = popStack(frame);
	if (lengthResult.error) return lengthResult.error;

	const offset = offsetResult.value;
	const length = lengthResult.value;

	if (length === 0n) {
		frame.output = new Uint8Array(0);
		frame.reverted = true;
		return null;
	}

	if (offset > 0xffffffffn || length > 0xffffffffn) {
		return { type: "OutOfBounds" };
	}

	const off = Number(offset);
	const len = Number(length);
	const endBytes = off + len;
	if (endBytes > 0xffffffff) {
		return { type: "OutOfBounds" };
	}

	// Charge memory expansion
	const memCost = memoryExpansionCost(frame, endBytes);
	const gasErr = consumeGas(frame, memCost);
	if (gasErr) return gasErr;

	const alignedSize = wordAlignedSize(endBytes);
	if (alignedSize > frame.memorySize) {
		frame.memorySize = alignedSize;
	}

	// Copy memory to output
	frame.output = new Uint8Array(len);
	for (let idx = 0; idx < len; idx++) {
		frame.output[idx] = readMemory(frame, off + idx);
	}

	frame.reverted = true;
	return null;
}
