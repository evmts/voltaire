import { CANCUN, isAtLeast } from "../../primitives/Hardfork/index.js";
import { consumeGas } from "../Frame/consumeGas.js";
import { memoryExpansionCost } from "../Frame/memoryExpansionCost.js";
import { popStack } from "../Frame/popStack.js";
import { readMemory } from "../Frame/readMemory.js";
import { writeMemory } from "../Frame/writeMemory.js";

/**
 * MCOPY opcode (0x5e) - Copy memory (EIP-5656, Cancun+)
 *
 * Pops dest, src, len from stack. Copies len bytes from src to dest.
 * Handles overlapping regions correctly using temporary buffer.
 * Gas cost: 3 + memory expansion + 3 * ceil(len / 32).
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function mcopy(frame) {
	if (frame.hardfork && !isAtLeast(frame.hardfork, CANCUN)) {
		return { type: "InvalidOpcode" };
	}

	const destResult = popStack(frame);
	if (destResult.error) return destResult.error;
	const srcResult = popStack(frame);
	if (srcResult.error) return srcResult.error;
	const lenResult = popStack(frame);
	if (lenResult.error) return lenResult.error;

	const dest = destResult.value;
	const src = srcResult.value;
	const len = lenResult.value;

	if (len === 0n) {
		const gasErr = consumeGas(frame, 3n);
		if (gasErr) return gasErr;
		frame.pc += 1;
		return null;
	}

	const maxSafe = BigInt(Number.MAX_SAFE_INTEGER);
	const maxEnd = (dest > src ? dest : src) + len;
	const memCost = memoryExpansionCost(frame, maxEnd);
	const copyCost = ((len + 31n) / 32n) * 3n;

	const gasErr = consumeGas(frame, 3n + memCost + copyCost);
	if (gasErr) return gasErr;

	if (dest > maxSafe || src > maxSafe || len > maxSafe || maxEnd > maxSafe) {
		return { type: "OutOfBounds" };
	}

	const destU32 = Number(dest);
	const srcU32 = Number(src);
	const lenU32 = Number(len);
	const requiredSize = Math.ceil(Number(maxEnd) / 32) * 32;
	if (requiredSize > frame.memorySize) frame.memorySize = requiredSize;

	const tmp = new Uint8Array(lenU32);
	for (let i = 0; i < lenU32; i++) {
		tmp[i] = readMemory(frame, srcU32 + i);
	}
	for (let i = 0; i < lenU32; i++) {
		writeMemory(frame, destU32 + i, /** @type {number} */ (tmp[i]));
	}

	frame.pc += 1;
	return null;
}
