import { consumeGas } from "../Frame/consumeGas.js";
import { memoryExpansionCost } from "../Frame/memoryExpansionCost.js";
import { popStack } from "../Frame/popStack.js";
import { writeMemory } from "../Frame/writeMemory.js";

/**
 * CALLDATACOPY opcode (0x37) - Copy input data in current environment to memory
 *
 * Stack: [destOffset, offset, length] => []
 * Gas: 3 (GasFastestStep) + memory expansion + copy cost
 *
 * Copies length bytes from calldata[offset:offset+length] to memory[destOffset:destOffset+length].
 * If offset + i >= calldata.length, remaining bytes are zero-padded.
 * Per Yellow Paper, length == 0 does not expand memory regardless of offsets.
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function calldatacopy(frame) {
	const destOffsetResult = popStack(frame);
	if (destOffsetResult.error) return destOffsetResult.error;
	const offsetResult = popStack(frame);
	if (offsetResult.error) return offsetResult.error;
	const lengthResult = popStack(frame);
	if (lengthResult.error) return lengthResult.error;

	const destOffset = destOffsetResult.value;
	const offset = offsetResult.value;
	const length = lengthResult.value;

	if (length === 0n) {
		const gasErr = consumeGas(frame, 3n);
		if (gasErr) return gasErr;
		frame.pc += 1;
		return null;
	}

	if (destOffset > 0xffffffffn || length > 0xffffffffn) {
		return { type: "OutOfBounds" };
	}

	const destOff = Number(destOffset);
	const len = Number(length);
	const endBytes = destOff + len;
	if (endBytes > 0xffffffff) return { type: "OutOfBounds" };

	const memCost = memoryExpansionCost(frame, endBytes);
	const copyCost = BigInt(Math.ceil(len / 32) * 3);
	const gasErr = consumeGas(frame, 3n + memCost + copyCost);
	if (gasErr) return gasErr;

	const alignedSize = Math.ceil(endBytes / 32) * 32;
	if (alignedSize > frame.memorySize) frame.memorySize = alignedSize;

	const srcBeyond = offset >= BigInt(frame.calldata.length);
	const srcOff = srcBeyond ? frame.calldata.length : Number(offset);
	for (let i = 0; i < len; i++) {
		const srcIdx = srcOff + i;
		const byte =
			!srcBeyond && srcIdx < frame.calldata.length
				? /** @type {number} */ (frame.calldata[srcIdx])
				: 0;
		writeMemory(frame, destOff + i, byte);
	}

	frame.pc += 1;
	return null;
}
