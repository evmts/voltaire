/**
 * Calculate memory expansion cost
 *
 * EVM memory cost formula: 3n + n²/512 where n is word count (exact BigInt arithmetic)
 *
 * @param {import("./FrameType.js").BrandedFrame} frame - Frame instance
 * @param {number | bigint} endBytes - Target memory size in bytes
 * @returns {bigint} Additional gas cost for expansion
 */
export function memoryExpansionCost(frame, endBytes) {
	const currentSize = BigInt(frame.memorySize);
	const targetSize = typeof endBytes === "bigint" ? endBytes : BigInt(endBytes);

	if (targetSize <= currentSize) return 0n;

	const newWords = (targetSize + 31n) / 32n;
	const newCost = newWords * 3n + (newWords * newWords) / 512n;

	const currentWords = (currentSize + 31n) / 32n;
	const currentCost = currentWords * 3n + (currentWords * currentWords) / 512n;

	return newCost - currentCost;
}
