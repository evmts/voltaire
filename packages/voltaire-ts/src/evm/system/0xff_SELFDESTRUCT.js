import { SelfdestructRefund } from "../../primitives/GasConstants/constants.js";
import { LONDON } from "../../primitives/Hardfork/index.js";
import { markAddressWarm } from "../context/gasCostAccessAddress.js";
import { runs, selfdestructCost } from "./callGas.js";
import { bigintToAddress, consumeGas, popStack } from "./callUtils.js";

/**
 * SELFDESTRUCT opcode (0xff) - Halt execution and register account for deletion
 *
 * Stack: [beneficiary] => []
 *
 * Charges gas, records the refund that London removed (EIP-3529) and stops the
 * frame. It does not move the balance or delete the account: the caller does
 * that, because from Cancun (EIP-6780) deletion depends on whether the account
 * was created in the same transaction.
 *
 * The refund applies once per account and transaction. A caller that runs this
 * twice for one account must remove the second refund.
 *
 * Without a host, the charge leaves out the 25000 gas for a new beneficiary.
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {import("../Host/HostType.js").BrandedHost} [host] - Host interface
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if operation fails
 */
export function selfdestruct(frame, host) {
	const popped = popStack(frame);
	if (popped.error) return popped.error;
	const beneficiary = bigintToAddress(popped.value);

	const gasErr = consumeGas(frame, selfdestructCost(frame, host, beneficiary));
	if (gasErr) return gasErr;
	if (frame.isStatic) return { type: "WriteProtection" };
	markAddressWarm(frame, beneficiary);

	if (!runs(frame, LONDON)) {
		frame.gasRefunds = (frame.gasRefunds ?? 0n) + SelfdestructRefund;
	}
	frame.stopped = true;
	return null;
}
