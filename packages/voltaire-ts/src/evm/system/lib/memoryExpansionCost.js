import { memoryExpansionCost as frameMemoryExpansionCost } from "../../Frame/memoryExpansionCost.js";

/**
 * Calculate memory expansion cost
 * @param {import("../../Frame/FrameType.js").BrandedFrame} frame
 * @param {number | bigint} endBytes
 * @returns {bigint}
 */
export function memoryExpansionCost(frame, endBytes) {
	return frameMemoryExpansionCost(frame, endBytes);
}
