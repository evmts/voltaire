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
	ISTANBUL,
	isAtLeast,
	LONDON,
} from "../../../primitives/Hardfork/index.js";
import * as Hex from "../../../primitives/Hex/index.js";
import * as Frame from "../../Frame/index.js";

const PRE_LONDON_CLEAR_REFUND = 15000n;
const ISTANBUL_SLOA_COST = 800n;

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
	const warmCost = isBerlinPlus ? WarmStorageRead : ISTANBUL_SLOA_COST;
	const cleanResetCost = isBerlinPlus ? SstoreReset - ColdSload : SstoreReset;

	let gasCost = isBerlinPlus && isCold ? ColdSload : 0n;
	let refundDelta = 0n;

	if (currentValue === newValue) {
		gasCost += warmCost;
		return { gasCost, refundDelta };
	}

	if (originalValue === currentValue) {
		if (originalValue === 0n) {
			gasCost += SstoreSet;
		} else {
			gasCost += cleanResetCost;
			if (newValue === 0n) {
				refundDelta += clearRefund;
			}
		}
		return { gasCost, refundDelta };
	}

	// Dirty slot: already modified earlier in this transaction
	gasCost += warmCost;
	if (originalValue !== 0n) {
		if (currentValue === 0n) {
			refundDelta -= clearRefund;
		} else if (newValue === 0n) {
			refundDelta += clearRefund;
		}
	}
	if (originalValue === newValue) {
		refundDelta +=
			originalValue === 0n ? SstoreSet - warmCost : cleanResetCost - warmCost;
	}
	return { gasCost, refundDelta };
}

/**
 * SSTORE (0x55) - Save word to storage (EIP-2200 / EIP-2929 / EIP-3529)
 *
 * @param {import("../../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {import("../../Host/HostType.js").BrandedHost} host - Host interface
 * @returns {import("../../Frame/FrameType.js").EvmError | null} Error if any
 */
export function sstore(frame, host) {
	if (frame.isStatic) {
		return { type: "WriteProtection" };
	}

	const keyResult = Frame.popStack(frame);
	if (keyResult.error) return keyResult.error;
	const key = keyResult.value;

	const valueResult = Frame.popStack(frame);
	if (valueResult.error) return valueResult.error;
	const value = valueResult.value;

	const requiresSentry = !frame.hardfork || isAtLeast(frame.hardfork, ISTANBUL);
	if (requiresSentry && frame.gasRemaining <= SstoreSentry) {
		return { type: "OutOfGas" };
	}

	const currentValue = host.getStorage(frame.address, key);
	const storageKey = getStorageMapKey(frame.address, key);
	const isCold = !(frame.accessedStorageKeys?.has(storageKey) ?? false);
	const hasOriginal = frame.storageOriginalValues?.has(storageKey) ?? false;
	const originalValue = hasOriginal
		? /** @type {bigint} */ (frame.storageOriginalValues?.get(storageKey))
		: currentValue;

	const { gasCost, refundDelta } = calculateSstoreGasAndRefund(
		originalValue,
		currentValue,
		value,
		isCold,
		frame.hardfork,
	);

	// Charge gas BEFORE mutating any frame tracking or storage state
	const gasError = Frame.consumeGas(frame, gasCost);
	if (gasError) return gasError;

	if (!frame.accessedStorageKeys) {
		frame.accessedStorageKeys = new Map();
	}
	frame.accessedStorageKeys.set(storageKey, true);

	if (!frame.storageOriginalValues) {
		frame.storageOriginalValues = new Map();
	}
	if (!hasOriginal) {
		frame.storageOriginalValues.set(storageKey, currentValue);
	}

	if (refundDelta !== 0n) {
		const nextRefund = (frame.gasRefunds ?? 0n) + refundDelta;
		frame.gasRefunds = nextRefund > 0n ? nextRefund : 0n;
	}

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
