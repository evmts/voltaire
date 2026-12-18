import { MidStep } from "../../primitives/GasConstants/constants.js";
import { consumeGas } from "../Frame/consumeGas.js";
import { popStack } from "../Frame/popStack.js";
import { isValidJumpDestCached } from "./jumpdestCache.js";

/**
 * JUMP opcode (0x56) - Unconditional jump
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if operation fails
 */
export function handler_0x56_JUMP(frame) {
	const { value: dest, error } = popStack(frame);
	if (error) return error;

	const gasErr = consumeGas(frame, MidStep);
	if (gasErr) return gasErr;

	if (dest >= BigInt(frame.bytecode.length)) {
		return { type: "InvalidJump" };
	}

	const destPc = Number(dest);
	if (!isValidJumpDestCached(frame.bytecode, destPc)) {
		return { type: "InvalidJump" };
	}

	frame.pc = destPc;
	return null;
}
