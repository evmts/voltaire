import { toHex } from "../../primitives/Address/toHex.js";
import {
	ColdAccountAccess,
	WarmStorageRead,
} from "../../primitives/GasConstants/constants.js";
import {
	BERLIN,
	CONSTANTINOPLE,
	ISTANBUL,
	isAtLeast,
	TANGERINE_WHISTLE,
} from "../../primitives/Hardfork/index.js";

/**
 * Calculate gas cost for account access with warm/cold distinction (EIP-2929)
 * without mutating `frame.accessedAddresses` (call `markAddressWarm` AFTER `consumeGas` succeeds).
 *
 * Hardfork-dependent costs:
 * - Berlin+: 2600 (cold) / 100 (warm) - EIP-2929
 * - Istanbul-Berlin: 700 (uniform)
 * - Tangerine Whistle-Istanbul: `tangerineCost` (400 for BALANCE/EXTCODEHASH, 700 for EXTCODESIZE/EXTCODECOPY)
 * - Pre-Tangerine Whistle: 20 (uniform)
 *
 * @param {*} frame - Frame with hardfork config
 * @param {import("../../primitives/Address/AddressType.js").AddressType} address - Address to check
 * @param {bigint} [tangerineCost=400n] - EIP-150 cost for Tangerine Whistle through Petersburg
 * @returns {bigint} Gas cost for the access
 */
export function gasCostAccessAddress(frame, address, tangerineCost = 400n) {
	// Default: Istanbul+ (700 gas uniform)
	if (!frame.hardfork) return 700n;

	const hardfork = frame.hardfork;

	// Berlin+: EIP-2929 warm/cold tracking (read-only until gas consumption succeeds)
	if (isAtLeast(hardfork, BERLIN)) {
		const addrHex = toHex(address);
		const isWarm = frame.accessedAddresses?.has(addrHex) ?? false;
		return isWarm ? WarmStorageRead : ColdAccountAccess;
	}

	// Istanbul-Berlin: 700 gas (EIP-1884)
	if (isAtLeast(hardfork, ISTANBUL)) {
		return 700n;
	}

	// Tangerine Whistle-Istanbul (EIP-150)
	if (isAtLeast(hardfork, TANGERINE_WHISTLE)) {
		return tangerineCost;
	}

	// Pre-Tangerine Whistle: 20 gas
	return 20n;
}

/**
 * Mark an address as warm in EIP-2929 access tracking after gas is consumed.
 * @param {*} frame - Frame with hardfork config
 * @param {import("../../primitives/Address/AddressType.js").AddressType} address - Accessed address
 */
export function markAddressWarm(frame, address) {
	if (!frame.hardfork || !isAtLeast(frame.hardfork, BERLIN)) return;
	if (!frame.accessedAddresses) {
		frame.accessedAddresses = new Set();
	}
	frame.accessedAddresses.add(toHex(address));
}

/**
 * Check if hardfork supports Constantinople or later
 *
 * Used for opcodes introduced in Constantinople (EIP-1052: EXTCODEHASH)
 *
 * @param {*} frame - Frame with hardfork config
 * @returns {boolean} True if hardfork is Constantinople or later
 */
export function supportsConstantinople(frame) {
	if (!frame.hardfork) return true; // Default to supporting if not specified

	const hardfork = frame.hardfork;
	return isAtLeast(hardfork, CONSTANTINOPLE);
}
