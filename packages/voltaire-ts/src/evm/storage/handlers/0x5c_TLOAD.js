import { TLoad } from "../../../primitives/GasConstants/constants.js";
import { CANCUN, isAtLeast } from "../../../primitives/Hardfork/index.js";
import * as Frame from "../../Frame/index.js";

/**
 * TLOAD (0x5c) - Load word from transient storage (EIP-1153, Cancun+)
 *
 * Stack: [key] => [value]
 * Gas: 100
 *
 * @param {import("../../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {import("../../Host/HostType.js").BrandedHost} host - Host interface
 * @returns {import("../../Frame/FrameType.js").EvmError | null} Error if any
 */
export function tload(frame, host) {
	if (frame.hardfork && !isAtLeast(frame.hardfork, CANCUN)) {
		return { type: "InvalidOpcode" };
	}

	const keyResult = Frame.popStack(frame);
	if (keyResult.error) return keyResult.error;
	const key = keyResult.value;

	const gasError = Frame.consumeGas(frame, TLoad);
	if (gasError) return gasError;

	const value = host.getTransientStorage(frame.address, key);
	const pushError = Frame.pushStack(frame, value);
	if (pushError) return pushError;

	frame.pc += 1;
	return null;
}
