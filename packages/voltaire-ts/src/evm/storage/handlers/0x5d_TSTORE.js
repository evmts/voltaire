import { TStore } from "../../../primitives/GasConstants/constants.js";
import { CANCUN, isAtLeast } from "../../../primitives/Hardfork/index.js";
import * as Frame from "../../Frame/index.js";

/**
 * TSTORE (0x5d) - Save word to transient storage (EIP-1153, Cancun+)
 *
 * Stack: [key, value] => []
 * Gas: 100
 *
 * @param {import("../../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {import("../../Host/HostType.js").BrandedHost} host - Host interface
 * @returns {import("../../Frame/FrameType.js").EvmError | null} Error if any
 */
export function tstore(frame, host) {
	if (frame.hardfork && !isAtLeast(frame.hardfork, CANCUN)) {
		return { type: "InvalidOpcode" };
	}

	if (frame.isStatic) {
		return { type: "WriteProtection" };
	}

	const keyResult = Frame.popStack(frame);
	if (keyResult.error) return keyResult.error;
	const valueResult = Frame.popStack(frame);
	if (valueResult.error) return valueResult.error;

	const gasError = Frame.consumeGas(frame, TStore);
	if (gasError) return gasError;

	host.setTransientStorage(frame.address, keyResult.value, valueResult.value);

	frame.pc += 1;
	return null;
}
