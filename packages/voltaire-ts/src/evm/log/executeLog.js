import {
	LogBase,
	LogData,
	LogTopic,
} from "../../primitives/GasConstants/constants.js";
import { consumeGas } from "../Frame/consumeGas.js";
import { memoryExpansionCost } from "../Frame/memoryExpansionCost.js";
import { popStack } from "../Frame/popStack.js";
import { readMemory } from "../Frame/readMemory.js";

/**
 * Shared implementation for LOG0..LOG4 opcodes (0xa0..0xa4).
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {0 | 1 | 2 | 3 | 4} topicCount - Number of topics to pop
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function executeLog(frame, topicCount) {
	if (frame.isStatic) {
		return { type: "WriteProtection" };
	}

	const offsetResult = popStack(frame);
	if (offsetResult.error) return offsetResult.error;
	const lengthResult = popStack(frame);
	if (lengthResult.error) return lengthResult.error;

	/** @type {bigint[]} */
	const topics = [];
	for (let i = 0; i < topicCount; i++) {
		const topicResult = popStack(frame);
		if (topicResult.error) return topicResult.error;
		topics.push(topicResult.value);
	}

	const offset = offsetResult.value;
	const length = lengthResult.value;
	if (length > Number.MAX_SAFE_INTEGER) return { type: "OutOfBounds" };
	if (length > 0n && offset > Number.MAX_SAFE_INTEGER) {
		return { type: "OutOfBounds" };
	}

	const len = Number(length);
	const off = len > 0 ? Number(offset) : 0;
	const endBytes = len > 0 ? off + len : 0;
	if (endBytes > Number.MAX_SAFE_INTEGER) return { type: "OutOfBounds" };

	const memCost = len > 0 ? memoryExpansionCost(frame, endBytes) : 0n;
	const totalGas =
		LogBase + BigInt(topicCount) * LogTopic + LogData * BigInt(len) + memCost;
	const gasError = consumeGas(frame, totalGas);
	if (gasError) return gasError;

	if (len > 0) {
		const alignedSize = Math.ceil(endBytes / 32) * 32;
		if (alignedSize > frame.memorySize) frame.memorySize = alignedSize;
	}

	const data = new Uint8Array(len);
	for (let i = 0; i < len; i++) {
		data[i] = readMemory(frame, off + i);
	}

	if (!frame.logs) frame.logs = [];
	frame.logs.push({ address: frame.address, topics, data });
	frame.pc += 1;
	return null;
}
