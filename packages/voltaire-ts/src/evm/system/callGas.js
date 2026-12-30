import {
	Call,
	CallGasRetentionDivisor,
	CallNewAccount,
	CallStipend,
	CallValueTransfer,
	Create,
	InitcodeWord,
	Keccak256Word,
	MaxInitcodeSize,
} from "../../primitives/GasConstants/constants.js";
import {
	BERLIN,
	DEFAULT,
	isAtLeast,
	PRAGUE,
	SHANGHAI,
	SPURIOUS_DRAGON,
	TANGERINE_WHISTLE,
} from "../../primitives/Hardfork/index.js";
import {
	gasCostAccessAddress,
	markAddressWarm,
} from "../context/gasCostAccessAddress.js";
import { memoryExpansionCost } from "../Frame/memoryExpansionCost.js";

/** @typedef {import("../../primitives/Address/AddressType.js").AddressType} Address */
/** @typedef {import("../Frame/FrameType.js").BrandedFrame} Frame */
/** @typedef {import("../Host/HostType.js").BrandedHost} Host */

/**
 * Whether the frame runs `fork` or a later one. A frame without a hardfork
 * runs the latest.
 * @param {Frame} frame
 * @param {import("../../primitives/Hardfork/HardforkType.js").HardforkType} fork
 * @returns {boolean}
 */
export function runs(frame, fork) {
	return isAtLeast(frame.hardfork ?? DEFAULT, fork);
}

/**
 * Whether an account has no balance, nonce or code (EIP-161)
 * @param {Host | undefined} host
 * @param {Address} address
 * @returns {boolean}
 */
export function isEmptyAccount(host, address) {
	return (
		host?.getBalance?.(address) === 0n &&
		host.getNonce?.(address) === 0n &&
		host.getCode?.(address).length === 0
	);
}

/**
 * Address an account delegates its code to (EIP-7702, Prague)
 * @param {Frame} frame
 * @param {Host | undefined} host
 * @param {Address} address
 * @returns {Address | undefined}
 */
function delegate(frame, host, address) {
	if (!runs(frame, PRAGUE)) return undefined;
	const code = host?.getCode?.(address);
	const isDelegated =
		code?.length === 23 &&
		code[0] === 0xef &&
		code[1] === 0x01 &&
		code[2] === 0x00;
	return isDelegated ? /** @type {Address} */ (code.slice(3)) : undefined;
}

/**
 * Gas to reach the target, and to reach its delegate if it has one
 * @param {Frame} frame
 * @param {Address} target
 * @param {Address | undefined} delegated
 * @returns {bigint}
 */
function accessCost(frame, target, delegated) {
	if (!runs(frame, TANGERINE_WHISTLE)) return Call;
	const cost = gasCostAccessAddress(frame, target, 700n);
	if (!delegated) return cost;
	const isSame = delegated.every((byte, i) => byte === target[i]);
	return cost + (isSame ? 100n : gasCostAccessAddress(frame, delegated, 700n));
}

/**
 * Whether a CALL pays for creating its target. Before Spurious Dragon an
 * absent account always cost extra; `Host` cannot tell absent from empty, so
 * this treats them alike.
 * @param {Frame} frame
 * @param {Host | undefined} host
 * @param {Address} target
 * @param {bigint} value
 * @returns {boolean}
 */
function paysForNewAccount(frame, host, target, value) {
	if (value === 0n && runs(frame, SPURIOUS_DRAGON)) return false;
	return isEmptyAccount(host, target);
}

/**
 * Gas a call sends to its callee, without the stipend
 * @param {Frame} frame
 * @param {bigint} requested
 * @param {bigint} gasCost
 * @returns {bigint}
 */
function forwardGas(frame, requested, gasCost) {
	// Before EIP-150 a call that asked for too much gas failed
	if (!runs(frame, TANGERINE_WHISTLE)) return requested;
	const left = frame.gasRemaining > gasCost ? frame.gasRemaining - gasCost : 0n;
	const most = left - left / CallGasRetentionDivisor;
	return requested < most ? requested : most;
}

/**
 * Charges a call and returns the gas it forwards, or `null` when out of gas.
 *
 * From Berlin, the target counts as cold unless `frame.accessedAddresses` has
 * it, as a lowercase `0x` string. Whoever starts the transaction must add the
 * sender, the recipient and the precompiles. A host that runs child frames
 * must share the set with them, and undo their additions when they fail.
 *
 * @param {Frame} frame
 * @param {Host | undefined} host
 * @param {{ callType: import("../InstructionHandlerType.js").CallType; gas: bigint; target: Address; transferValue: bigint; memoryEnd: number }} call
 * @returns {{ forwardedGas: bigint; availableGas: bigint } | null}
 */
export function chargeCall(frame, host, call) {
	const { callType, target, transferValue } = call;
	const delegated = delegate(frame, host, target);
	let gasCost = accessCost(frame, target, delegated);
	if (transferValue > 0n) gasCost += CallValueTransfer;
	if (
		callType === "CALL" &&
		paysForNewAccount(frame, host, target, transferValue)
	) {
		gasCost += CallNewAccount;
	}
	if (call.memoryEnd > 0) gasCost += memoryExpansionCost(frame, call.memoryEnd);

	const forwardedGas = forwardGas(frame, call.gas, gasCost);
	if (frame.gasRemaining < gasCost + forwardedGas) {
		frame.gasRemaining = 0n;
		return null;
	}
	frame.gasRemaining -= gasCost + forwardedGas;
	markAddressWarm(frame, target);
	if (delegated) markAddressWarm(frame, delegated);
	return {
		forwardedGas,
		availableGas:
			transferValue > 0n ? forwardedGas + CallStipend : forwardedGas,
	};
}

/**
 * Gas for a contract creation before it runs, or `null` when the init code is
 * too long (EIP-3860, Shanghai)
 * @param {Frame} frame
 * @param {"CREATE" | "CREATE2"} opName
 * @param {{ len: number; endBytes: number }} bounds
 * @returns {bigint | null}
 */
export function createCost(frame, opName, bounds) {
	const words = BigInt(Math.ceil(bounds.len / 32));
	let gasCost = Create;
	if (opName === "CREATE2") gasCost += Keccak256Word * words;
	if (runs(frame, SHANGHAI)) {
		if (BigInt(bounds.len) > MaxInitcodeSize) return null;
		gasCost += InitcodeWord * words;
	}
	if (bounds.len > 0) gasCost += memoryExpansionCost(frame, bounds.endBytes);
	return gasCost;
}

/**
 * Gas a creation passes to the init code
 * @param {Frame} frame
 * @returns {bigint}
 */
export function createGasLimit(frame) {
	const left = frame.gasRemaining;
	if (!runs(frame, TANGERINE_WHISTLE)) return left;
	return left - left / CallGasRetentionDivisor;
}

/**
 * SELFDESTRUCT gas
 * @param {Frame} frame
 * @param {Host | undefined} host
 * @param {Address} beneficiary
 * @returns {bigint}
 */
export function selfdestructCost(frame, host, beneficiary) {
	if (!runs(frame, TANGERINE_WHISTLE)) return 0n;
	let gasCost = 5000n;
	if (runs(frame, BERLIN)) {
		const access = gasCostAccessAddress(frame, beneficiary);
		if (access > 100n) gasCost += access;
	}
	const balance = host?.getBalance?.(frame.address) ?? 0n;
	if (paysForNewAccount(frame, host, beneficiary, balance)) {
		gasCost += CallNewAccount;
	}
	return gasCost;
}
