import { SlowStep } from "../../primitives/GasConstants/constants.js";
import { consumeGas } from "../Frame/consumeGas.js";
import { popStack } from "../Frame/popStack.js";
import { isValidJumpDestCached } from "./jumpdestCache.js";

/**
 * JUMPI opcode (0x57) - Conditional jump
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if operation fails
 */
export function handler_0x57_JUMPI(frame) {
	const destResult = popStack(frame);
	if (destResult.error) return destResult.error;
	const dest = destResult.value;

	const conditionResult = popStack(frame);
	if (conditionResult.error) return conditionResult.error;
	const condition = conditionResult.value;

	const gasErr = consumeGas(frame, SlowStep);
	if (gasErr) return gasErr;

	if (condition !== 0n) {
		if (dest >= BigInt(frame.bytecode.length)) {
			return { type: "InvalidJump" };
		}

		const destPc = Number(dest);
		if (!isValidJumpDestCached(frame.bytecode, destPc)) {
			return { type: "InvalidJump" };
		}

		frame.pc = destPc;
	} else {
		frame.pc += 1;
	}

	return null;
}
