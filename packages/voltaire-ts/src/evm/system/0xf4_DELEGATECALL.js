import { HOMESTEAD, isAtLeast } from "../../primitives/Hardfork/index.js";
import { executeCall, popStack } from "./callUtils.js";

/**
 * DELEGATECALL opcode (0xf4) - Message call with another account's code, preserving msg.sender and msg.value (EIP-7, Homestead+)
 *
 * Stack: [gas, address, inOffset, inLength, outOffset, outLength] => [success]
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {import("../Host/HostType.js").BrandedHost} [host] - Host interface (optional)
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function delegatecall(frame, host) {
	if (frame.hardfork && !isAtLeast(frame.hardfork, HOMESTEAD)) {
		return { type: "InvalidOpcode" };
	}

	const gas = popStack(frame);
	if (gas.error) return gas.error;
	const address = popStack(frame);
	if (address.error) return address.error;
	const inOffset = popStack(frame);
	if (inOffset.error) return inOffset.error;
	const inLength = popStack(frame);
	if (inLength.error) return inLength.error;
	const outOffset = popStack(frame);
	if (outOffset.error) return outOffset.error;
	const outLength = popStack(frame);
	if (outLength.error) return outLength.error;

	return executeCall(frame, host, {
		callType: "DELEGATECALL",
		gas: gas.value,
		address: address.value,
		value: frame.value,
		transferValue: 0n,
		caller: frame.caller,
		isStatic: frame.isStatic,
		collectLogs: true,
		inOffset: inOffset.value,
		inLength: inLength.value,
		outOffset: outOffset.value,
		outLength: outLength.value,
	});
}
