import { executeCall, popStack } from "./callUtils.js";

/**
 * CALLCODE opcode (0xf2) - Message call into this account with another account's code
 *
 * Stack: [gas, address, value, inOffset, inLength, outOffset, outLength] => [success]
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {import("../Host/HostType.js").BrandedHost} [host] - Host interface (optional)
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function callcode(frame, host) {
	const gas = popStack(frame);
	if (gas.error) return gas.error;
	const address = popStack(frame);
	if (address.error) return address.error;
	const value = popStack(frame);
	if (value.error) return value.error;
	const inOffset = popStack(frame);
	if (inOffset.error) return inOffset.error;
	const inLength = popStack(frame);
	if (inLength.error) return inLength.error;
	const outOffset = popStack(frame);
	if (outOffset.error) return outOffset.error;
	const outLength = popStack(frame);
	if (outLength.error) return outLength.error;

	return executeCall(frame, host, {
		callType: "CALLCODE",
		gas: gas.value,
		address: address.value,
		value: value.value,
		transferValue: value.value,
		caller: frame.address,
		isStatic: frame.isStatic,
		collectLogs: true,
		inOffset: inOffset.value,
		inLength: inLength.value,
		outOffset: outOffset.value,
		outLength: outLength.value,
	});
}
