import { BYZANTIUM, isAtLeast } from "../../primitives/Hardfork/index.js";
import { executeCall, popStack } from "./callUtils.js";

/**
 * STATICCALL opcode (0xfa) - Static message call (EIP-214, Byzantium+)
 *
 * Stack: [gas, address, inOffset, inLength, outOffset, outLength] => [success]
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {import("../Host/HostType.js").BrandedHost} [host] - Host interface (optional)
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function staticcall(frame, host) {
	if (frame.hardfork && !isAtLeast(frame.hardfork, BYZANTIUM)) {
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
		callType: "STATICCALL",
		gas: gas.value,
		address: address.value,
		value: 0n,
		transferValue: 0n,
		caller: frame.address,
		isStatic: true,
		collectLogs: false,
		inOffset: inOffset.value,
		inLength: inLength.value,
		outOffset: outOffset.value,
		outLength: outLength.value,
	});
}
