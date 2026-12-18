import { executeCreate, popStack } from "./callUtils.js";

/**
 * CREATE opcode (0xf0) - Create a new contract
 *
 * Stack: [value, offset, length] => [address]
 * Gas: 32000 + memory expansion + init code word cost (EIP-3860)
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {import("../Host/HostType.js").BrandedHost} [host] - Host interface (optional)
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function create(frame, host) {
	if (frame.isStatic) {
		return { type: "WriteProtection" };
	}

	const resultValue = popStack(frame);
	if (resultValue.error) return resultValue.error;
	const resultOffset = popStack(frame);
	if (resultOffset.error) return resultOffset.error;
	const resultLength = popStack(frame);
	if (resultLength.error) return resultLength.error;

	return executeCreate(frame, host, {
		opName: "CREATE",
		value: resultValue.value,
		offset: resultOffset.value,
		length: resultLength.value,
	});
}
