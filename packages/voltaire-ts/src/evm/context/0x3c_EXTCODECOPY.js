import { fromNumber } from "../../primitives/Address/fromNumber.js";
import { Copy } from "../../primitives/GasConstants/constants.js";
import { consumeGas } from "../Frame/consumeGas.js";
import { memoryExpansionCost } from "../Frame/memoryExpansionCost.js";
import { popStack } from "../Frame/popStack.js";
import { writeMemory } from "../Frame/writeMemory.js";
import {
	gasCostAccessAddress,
	markAddressWarm,
} from "./gasCostAccessAddress.js";

/**
 * Calculate copy gas cost based on size (3 gas per word)
 * @param {number} size - Size in bytes
 * @returns {bigint} Gas cost
 */
function copyGasCost(size) {
	return BigInt(Math.ceil(size / 32)) * Copy;
}

/**
 * Copy `len` bytes from `code[offset..]` into `frame` memory at `dest`, zero-padding past end.
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {Uint8Array} code
 * @param {number} dest
 * @param {bigint} offset
 * @param {number} len
 */
function copyCodeWithZeroPad(frame, code, dest, offset, len) {
	const srcBeyond = offset >= BigInt(code.length);
	const srcOff = srcBeyond ? code.length : Number(offset);
	for (let i = 0; i < len; i++) {
		const srcIdx = srcOff + i;
		const byte = !srcBeyond && srcIdx < code.length ? (code[srcIdx] ?? 0) : 0;
		writeMemory(frame, dest + i, byte);
	}
}

/**
 * EXTCODECOPY opcode (0x3c) - Copy an account's code to memory
 *
 * Stack: [address, destOffset, offset, size] => []
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {import("../Host/HostType.js").BrandedHost} host - Host interface
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function extcodecopy(frame, host) {
	const addrResult = popStack(frame);
	if (addrResult.error) return addrResult.error;
	const destOffsetResult = popStack(frame);
	if (destOffsetResult.error) return destOffsetResult.error;
	const offsetResult = popStack(frame);
	if (offsetResult.error) return offsetResult.error;
	const sizeResult = popStack(frame);
	if (sizeResult.error) return sizeResult.error;

	const addr = fromNumber(addrResult.value);
	const destOffset = destOffsetResult.value;
	const offset = offsetResult.value;
	const size = sizeResult.value;

	const accessCost = gasCostAccessAddress(frame, addr, 700n);
	if (size === 0n) {
		const gasErr = consumeGas(frame, accessCost);
		if (gasErr) return gasErr;
		markAddressWarm(frame, addr);
		frame.pc += 1;
		return null;
	}

	if (destOffset > 0xffffffffn || size > 0xffffffffn) {
		return { type: "OutOfBounds" };
	}
	const dest = Number(destOffset);
	const len = Number(size);
	const endBytes = dest + len;
	if (endBytes > 0xffffffff) return { type: "OutOfBounds" };

	const memCost = memoryExpansionCost(frame, endBytes);
	const gasErr = consumeGas(frame, accessCost + copyGasCost(len) + memCost);
	if (gasErr) return gasErr;
	markAddressWarm(frame, addr);

	const alignedSize = Math.ceil(endBytes / 32) * 32;
	if (alignedSize > frame.memorySize) frame.memorySize = alignedSize;
	copyCodeWithZeroPad(frame, host.getCode(addr), dest, offset, len);

	frame.pc += 1;
	return null;
}
