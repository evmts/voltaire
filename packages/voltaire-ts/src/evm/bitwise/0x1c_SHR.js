import { CONSTANTINOPLE, isAtLeast } from "../../primitives/Hardfork/index.js";

/**
 * SHR opcode (0x1c) - Logical shift right (EIP-145, Constantinople+)
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function handle(frame) {
	if (frame.hardfork && !isAtLeast(frame.hardfork, CONSTANTINOPLE)) {
		return { type: "InvalidOpcode" };
	}

	if (frame.stack.length < 2) return { type: "StackUnderflow" };

	if (frame.gasRemaining < 3n) {
		frame.gasRemaining = 0n;
		return { type: "OutOfGas" };
	}
	frame.gasRemaining -= 3n;

	const shift = /** @type {bigint} */ (frame.stack.pop());
	const value = /** @type {bigint} */ (frame.stack.pop());

	const result = shift >= 256n ? 0n : value >> shift;
	frame.stack.push(result);
	frame.pc += 1;
	return null;
}
