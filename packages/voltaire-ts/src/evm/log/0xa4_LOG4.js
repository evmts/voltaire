import { executeLog } from "./executeLog.js";

/**
 * LOG4 (0xa4) - Log with 4 topics
 *
 * Stack: [offset, length, topic0, topic1, topic2, topic3] => []
 * Gas: 375 (base) + 1500 (4 topics) + 8 * dataLength + memory expansion
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function handler_0xa4_LOG4(frame) {
	return executeLog(frame, 4);
}
