import { CONSTANTINOPLE, isAtLeast } from "../../primitives/Hardfork/index.js";
import { executeCreate, popStack } from "./callUtils.js";

/**
 * CREATE2 opcode (0xf5) - Create a new contract with deterministic address (EIP-1014, Constantinople+)
 *
 * Stack: [value, offset, length, salt] => [address]
 * Gas: 32000 + memory expansion + init code word cost + keccak256 cost
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {import("../Host/HostType.js").BrandedHost} [host] - Host interface (optional)
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function create2(frame, host) {
	if (frame.hardfork && !isAtLeast(frame.hardfork, CONSTANTINOPLE)) {
		return { type: "InvalidOpcode" };
	}
	if (frame.isStatic) {
		return { type: "WriteProtection" };
	}

	const resultValue = popStack(frame);
	if (resultValue.error) return resultValue.error;
	const resultOffset = popStack(frame);
	if (resultOffset.error) return resultOffset.error;
	const resultLength = popStack(frame);
	if (resultLength.error) return resultLength.error;
	const resultSalt = popStack(frame);
	if (resultSalt.error) return resultSalt.error;

	return executeCreate(frame, host, {
		opName: "CREATE2",
		value: resultValue.value,
		offset: resultOffset.value,
		length: resultLength.value,
		salt: resultSalt.value,
	});
}
