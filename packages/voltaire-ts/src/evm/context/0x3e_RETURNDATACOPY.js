import { BYZANTIUM, isAtLeast } from "../../primitives/Hardfork/index.js";
import { consumeGas } from "../Frame/consumeGas.js";
import { memoryExpansionCost } from "../Frame/memoryExpansionCost.js";
import { popStack } from "../Frame/popStack.js";
import { writeMemory } from "../Frame/writeMemory.js";

/**
 * RETURNDATACOPY opcode (0x3e) - Copy output data from the previous call to memory
 *
 * Stack: [destOffset, offset, length] => []
 * Gas: 3 (GasFastestStep) + memory expansion + copy cost
 *
 * EIP-211: Introduced in Byzantium hardfork.
 * Throws OutOfBounds if offset + length > returnData.length (even when length == 0).
 * Does not expand memory or validate destOffset when length == 0.
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function returndatacopy(frame) {
	if (frame.hardfork && !isAtLeast(frame.hardfork, BYZANTIUM)) {
		return { type: "InvalidOpcode" };
	}

	const destOffsetResult = popStack(frame);
	if (destOffsetResult.error) return destOffsetResult.error;
	const offsetResult = popStack(frame);
	if (offsetResult.error) return offsetResult.error;
	const lengthResult = popStack(frame);
	if (lengthResult.error) return lengthResult.error;

	const destOffset = destOffsetResult.value;
	const offset = offsetResult.value;
	const length = lengthResult.value;

	// EIP-211: overflow-safe returnData bounds check applies even when length == 0
	const rdLen = BigInt(frame.returnData.length);
	if (offset > rdLen || length > rdLen - offset) {
		return { type: "OutOfBounds" };
	}

	if (length === 0n) {
		const gasErr = consumeGas(frame, 3n);
		if (gasErr) return gasErr;
		frame.pc += 1;
		return null;
	}

	if (destOffset > 0xffffffffn) return { type: "OutOfBounds" };
	const destOff = Number(destOffset);
	const srcOff = Number(offset);
	const len = Number(length);
	const endBytes = destOff + len;
	if (endBytes > 0xffffffff) return { type: "OutOfBounds" };

	const memCost = memoryExpansionCost(frame, endBytes);
	const copyCost = BigInt(Math.ceil(len / 32) * 3);
	const gasErr = consumeGas(frame, 3n + memCost + copyCost);
	if (gasErr) return gasErr;

	const alignedSize = Math.ceil(endBytes / 32) * 32;
	if (alignedSize > frame.memorySize) frame.memorySize = alignedSize;

	for (let i = 0; i < len; i++) {
		writeMemory(
			frame,
			destOff + i,
			/** @type {number} */ (frame.returnData[srcOff + i]),
		);
	}

	frame.pc += 1;
	return null;
}
