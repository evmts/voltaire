import { CONSTANTINOPLE, isAtLeast } from "../../primitives/Hardfork/index.js";

/**
 * SAR opcode (0x1d) - Arithmetic shift right (EIP-145, Constantinople+)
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

	const MIN_SIGNED = 1n << 255n;
	const valueSigned = value >= MIN_SIGNED ? value - (1n << 256n) : value;

	let result;
	if (shift >= 256n) {
		result = valueSigned < 0n ? (1n << 256n) - 1n : 0n;
	} else {
		const shifted = valueSigned >> shift;
		result = shifted < 0n ? (1n << 256n) + shifted : shifted;
	}

	frame.stack.push(result);
	frame.pc += 1;
	return null;
}
