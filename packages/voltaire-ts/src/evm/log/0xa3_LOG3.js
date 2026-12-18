import { executeLog } from "./executeLog.js";

/**
 * LOG3 (0xa3) - Log with 3 topics
 *
 * Stack: [offset, length, topic0, topic1, topic2] => []
 * Gas: 375 (base) + 1125 (3 topics) + 8 * dataLength + memory expansion
 *
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame - Frame instance
 * @returns {import("../Frame/FrameType.js").EvmError | null} Error if any
 */
export function handler_0xa3_LOG3(frame) {
	return executeLog(frame, 3);
}
