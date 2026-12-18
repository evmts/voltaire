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
 * Pop `topicCount` topic words from the frame stack.
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {number} topicCount
 * @returns {{ topics?: bigint[]; error?: import("../Frame/FrameType.js").EvmError }}
 */
function popLogTopics(frame, topicCount) {
	/** @type {bigint[]} */
	const topics = [];
	for (let i = 0; i < topicCount; i++) {
		const topicResult = popStack(frame);
		if (topicResult.error) return { error: topicResult.error };
		topics.push(topicResult.value);
	}
	return { topics };
}

/**
 * Validate and convert log memory offset/length into bounded JS numbers.
 * @param {bigint} offset
 * @param {bigint} length
 * @returns {{ off: number; len: number; endBytes: number } | null}
 */
function parseLogMemoryBounds(offset, length) {
	if (length > Number.MAX_SAFE_INTEGER) return null;
	if (length > 0n && offset > Number.MAX_SAFE_INTEGER) return null;
	const len = Number(length);
	const off = len > 0 ? Number(offset) : 0;
	const endBytes = len > 0 ? off + len : 0;
	return endBytes > Number.MAX_SAFE_INTEGER ? null : { off, len, endBytes };
}

/**
 * Shared implementation for LOG0..LOG4 opcodes (0xa0..0xa4).
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @param {0 | 1 | 2 | 3 | 4} topicCount - Number of topics to pop
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function executeLog(frame, topicCount) {
	if (frame.isStatic) return { type: "WriteProtection" };

	const offsetResult = popStack(frame);
	if (offsetResult.error) return offsetResult.error;
	const lengthResult = popStack(frame);
	if (lengthResult.error) return lengthResult.error;

	const popped = popLogTopics(frame, topicCount);
	if (popped.error || !popped.topics) {
		return popped.error ?? { type: "StackUnderflow" };
	}

	const bounds = parseLogMemoryBounds(offsetResult.value, lengthResult.value);
	if (!bounds) return { type: "OutOfBounds" };

	const memCost =
		bounds.len > 0 ? memoryExpansionCost(frame, bounds.endBytes) : 0n;
	const totalGas =
		LogBase +
		BigInt(topicCount) * LogTopic +
		LogData * BigInt(bounds.len) +
		memCost;
	const gasError = consumeGas(frame, totalGas);
	if (gasError) return gasError;

	if (bounds.len > 0) {
		const alignedSize = Math.ceil(bounds.endBytes / 32) * 32;
		if (alignedSize > frame.memorySize) frame.memorySize = alignedSize;
	}

	const data = new Uint8Array(bounds.len);
	for (let i = 0; i < bounds.len; i++) {
		data[i] = readMemory(frame, bounds.off + i);
	}

	frame.logs = frame.logs ?? [];
	frame.logs.push({ address: frame.address, topics: popped.topics, data });
	frame.pc += 1;
	return null;
}
