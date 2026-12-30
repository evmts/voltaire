import {
	ColdSload,
	WarmStorageRead,
} from "../../../primitives/GasConstants/constants.js";
import {
	BERLIN,
	ISTANBUL,
	isAtLeast,
	TANGERINE_WHISTLE,
} from "../../../primitives/Hardfork/index.js";
import * as Hex from "../../../primitives/Hex/index.js";
import * as Frame from "../../Frame/index.js";

/**
 * SLOAD gas before warm and cold access existed (EIP-2929, Berlin)
 * @param {import("../../../primitives/Hardfork/HardforkType.js").HardforkType} hardfork
 * @returns {bigint}
 */
function flatSloadCost(hardfork) {
	if (isAtLeast(hardfork, ISTANBUL)) return 800n; // EIP-1884
	if (isAtLeast(hardfork, TANGERINE_WHISTLE)) return 200n; // EIP-150
	return 50n;
}

/**
 * Gas for this access; marks the slot warm from Berlin on
 * @param {import("../../Frame/FrameType.js").BrandedFrame} frame
 * @param {bigint} key
 * @returns {bigint}
 */
function accessCost(frame, key) {
	if (frame.hardfork && !isAtLeast(frame.hardfork, BERLIN)) {
		return flatSloadCost(frame.hardfork);
	}
	frame.accessedStorageKeys = frame.accessedStorageKeys ?? new Map();
	const storageKey = getStorageMapKey(frame.address, key);
	if (frame.accessedStorageKeys.has(storageKey)) return WarmStorageRead;
	frame.accessedStorageKeys.set(storageKey, true);
	return ColdSload;
}

/**
 * SLOAD (0x54) - Load word from storage
 *
 * Stack:
 *   in: key
 *   out: value
 *
 * Gas: 100 (warm) or 2100 (cold) from Berlin (EIP-2929), 800 from Istanbul,
 * 200 from Tangerine Whistle, 50 before
 *
 * EIP-2929 (Berlin+): Warm/cold storage access tracking
 * - First access to slot: 2100 gas (cold)
 * - Subsequent accesses: 100 gas (warm)
 * - Slot is marked warm for rest of transaction
 *
 * @param {import("../../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {import("../../Host/HostType.js").BrandedHost} host - Host interface
 * @returns {import("../../Frame/FrameType.js").EvmError | null} Error if any
 */
export function sload(frame, host) {
	// Pop key from stack
	const keyResult = Frame.popStack(frame);
	if (keyResult.error) return keyResult.error;
	const key = keyResult.value;

	const gasError = Frame.consumeGas(frame, accessCost(frame, key));
	if (gasError) return gasError;

	// Load from storage via host
	const value = host.getStorage(frame.address, key);

	// Push value onto stack
	const pushError = Frame.pushStack(frame, value);
	if (pushError) return pushError;

	frame.pc += 1;
	return null;
}

/**
 * Get consistent storage key for tracking accessed slots
 * @param {Uint8Array} address
 * @param {bigint} slot
 * @returns {string}
 */
function getStorageMapKey(address, slot) {
	return `${Hex.fromBytes(address).slice(2)}-${slot.toString(16)}`;
}
