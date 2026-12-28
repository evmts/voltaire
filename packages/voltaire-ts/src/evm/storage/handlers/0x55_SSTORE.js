import {
	ColdSload,
	SstoreRefund,
	SstoreReset,
	SstoreSentry,
	SstoreSet,
	WarmStorageRead,
} from "../../../primitives/GasConstants/constants.js";
import {
	BERLIN,
	CONSTANTINOPLE,
	ISTANBUL,
	isAtLeast,
	LONDON,
	PETERSBURG,
} from "../../../primitives/Hardfork/index.js";
import * as Hex from "../../../primitives/Hex/index.js";
import * as Frame from "../../Frame/index.js";

const PRE_LONDON_CLEAR_REFUND = 15000n;
const ISTANBUL_SLOAD_COST = 800n;
const CONSTANTINOPLE_NOOP_COST = 200n;

/**
 * Whether gas depends on the slot's value at the start of the transaction.
 * EIP-1283 added this in Constantinople, Petersburg removed it, and Istanbul
 * brought it back as EIP-2200.
 * @param {import("../../../primitives/Hardfork/HardforkType.js").HardforkType | undefined} hardfork
 */
function hasNetMetering(hardfork) {
	if (!hardfork || isAtLeast(hardfork, ISTANBUL)) return true;
	return (
		isAtLeast(hardfork, CONSTANTINOPLE) && !isAtLeast(hardfork, PETERSBURG)
	);
}

/**
 * Gas and refund without net metering: only the current and new value count
 * @param {bigint} currentValue
 * @param {bigint} newValue
 * @returns {{ gasCost: bigint; refundDelta: bigint }}
 */
function simpleSstoreGasAndRefund(currentValue, newValue) {
	if (currentValue === 0n) {
		return {
			gasCost: newValue === 0n ? SstoreReset : SstoreSet,
			refundDelta: 0n,
		};
	}
	return {
		gasCost: SstoreReset,
		refundDelta: newValue === 0n ? PRE_LONDON_CLEAR_REFUND : 0n,
	};
}

/**
 * Gas to write a slot that already changed in this transaction
 * @param {import("../../../primitives/Hardfork/HardforkType.js").HardforkType | undefined} hardfork
 */
function rewriteCost(hardfork) {
	if (!hardfork || isAtLeast(hardfork, BERLIN)) return WarmStorageRead;
	return isAtLeast(hardfork, ISTANBUL)
		? ISTANBUL_SLOAD_COST
		: CONSTANTINOPLE_NOOP_COST;
}

/**
 * Compute refund delta for a dirty storage slot update (EIP-2200 / EIP-3529).
 * @param {bigint} originalValue
 * @param {bigint} currentValue
 * @param {bigint} newValue
 * @param {bigint} clearRefund
 * @param {bigint} warmCost
 * @param {bigint} cleanResetCost
 * @returns {bigint}
 */
function calculateDirtyRefund(
	originalValue,
	currentValue,
	newValue,
	clearRefund,
	warmCost,
	cleanResetCost,
) {
	let refundDelta = 0n;
	if (originalValue !== 0n) {
		if (currentValue === 0n) refundDelta -= clearRefund;
		else if (newValue === 0n) refundDelta += clearRefund;
	}
	if (originalValue === newValue) {
		refundDelta +=
			originalValue === 0n ? SstoreSet - warmCost : cleanResetCost - warmCost;
	}
	return refundDelta;
}

/**
 * Compute EIP-2200 / EIP-2929 / EIP-3529 SSTORE gas cost and refund delta without mutating frame.
 * @param {bigint} originalValue
 * @param {bigint} currentValue
 * @param {bigint} newValue
 * @param {boolean} isCold
 * @param {import("../../../primitives/Hardfork/HardforkType.js").HardforkType | undefined} hardfork
 * @returns {{ gasCost: bigint; refundDelta: bigint }}
 */
function calculateSstoreGasAndRefund(
	originalValue,
	currentValue,
	newValue,
	isCold,
	hardfork,
) {
	const isBerlinPlus = !hardfork || isAtLeast(hardfork, BERLIN);
	const isLondonPlus = !hardfork || isAtLeast(hardfork, LONDON);
	const clearRefund = isLondonPlus ? SstoreRefund : PRE_LONDON_CLEAR_REFUND;
	const warmCost = rewriteCost(hardfork);
	const cleanResetCost = isBerlinPlus ? SstoreReset - ColdSload : SstoreReset;
	const coldCost = isBerlinPlus && isCold ? ColdSload : 0n;

	if (currentValue === newValue) {
		return { gasCost: coldCost + warmCost, refundDelta: 0n };
	}

	if (originalValue === currentValue) {
		if (originalValue === 0n) {
			return { gasCost: coldCost + SstoreSet, refundDelta: 0n };
		}
		return {
			gasCost: coldCost + cleanResetCost,
			refundDelta: newValue === 0n ? clearRefund : 0n,
		};
	}

	return {
		gasCost: coldCost + warmCost,
		refundDelta: calculateDirtyRefund(
			originalValue,
			currentValue,
			newValue,
			clearRefund,
			warmCost,
			cleanResetCost,
		),
	};
}

/**
 * Record slot warming, original value snapshot, and refund counter after gas succeeds.
 * @param {import("../../Frame/FrameType.js").BrandedFrame} frame
 * @param {string} storageKey
 * @param {bigint} currentValue
 * @param {boolean} hasOriginal
 * @param {bigint} refundDelta
 */
function commitSstoreTracking(
	frame,
	storageKey,
	currentValue,
	hasOriginal,
	refundDelta,
) {
	frame.accessedStorageKeys = frame.accessedStorageKeys ?? new Map();
	frame.accessedStorageKeys.set(storageKey, true);
	frame.storageOriginalValues = frame.storageOriginalValues ?? new Map();
	if (!hasOriginal) {
		frame.storageOriginalValues.set(storageKey, currentValue);
	}
	if (refundDelta !== 0n) {
		const nextRefund = (frame.gasRefunds ?? 0n) + refundDelta;
		frame.gasRefunds = nextRefund > 0n ? nextRefund : 0n;
	}
}

/**
 * SSTORE (0x55) - Save word to storage (EIP-1283 / EIP-2200 / EIP-2929 / EIP-3529)
 *
 * @param {import("../../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {import("../../Host/HostType.js").BrandedHost} host - Host interface
 * @returns {import("../../Frame/FrameType.js").EvmError | null} Error if any
 */
export function sstore(frame, host) {
	if (frame.isStatic) return { type: "WriteProtection" };

	const keyResult = Frame.popStack(frame);
	if (keyResult.error) return keyResult.error;
	const valueResult = Frame.popStack(frame);
	if (valueResult.error) return valueResult.error;

	const requiresSentry = !frame.hardfork || isAtLeast(frame.hardfork, ISTANBUL);
	if (requiresSentry && frame.gasRemaining <= SstoreSentry) {
		return { type: "OutOfGas" };
	}

	const key = keyResult.value;
	const value = valueResult.value;
	const currentValue = host.getStorage(frame.address, key);
	const storageKey = getStorageMapKey(frame.address, key);
	const isCold = !(frame.accessedStorageKeys?.has(storageKey) ?? false);
	const hasOriginal = frame.storageOriginalValues?.has(storageKey) ?? false;
	const originalValue = hasOriginal
		? /** @type {bigint} */ (frame.storageOriginalValues?.get(storageKey))
		: currentValue;

	const { gasCost, refundDelta } = hasNetMetering(frame.hardfork)
		? calculateSstoreGasAndRefund(
				originalValue,
				currentValue,
				value,
				isCold,
				frame.hardfork,
			)
		: simpleSstoreGasAndRefund(currentValue, value);
	const gasError = Frame.consumeGas(frame, gasCost);
	if (gasError) return gasError;

	commitSstoreTracking(
		frame,
		storageKey,
		currentValue,
		hasOriginal,
		refundDelta,
	);
	host.setStorage(frame.address, key, value);
	frame.pc += 1;
	return null;
}

/**
 * Get consistent storage key for tracking accessed slots and original values
 * @param {Uint8Array} address
 * @param {bigint} slot
 * @returns {string}
 */
function getStorageMapKey(address, slot) {
	return `${Hex.fromBytes(address).slice(2)}-${slot.toString(16)}`;
}
