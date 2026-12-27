import * as Eip1559 from "./eip1559Constants.js";

/**
 * Calculate next block's base fee using EIP-1559 formula (constructor form)
 *
 * Formula:
 * - gasTarget = gasLimit / 2
 * - If gasUsed > gasTarget: baseFee increases (up to 12.5%)
 * - If gasUsed < gasTarget: baseFee decreases (up to 12.5%), including an
 *   empty parent block (gasUsed = 0 -> -12.5%)
 * - Upward changes are at least 1 wei; downward changes have no minimum
 * - If gasUsed == gasTarget: baseFee stays same
 *
 * @see https://voltaire.tevm.sh/primitives/feemarket for FeeMarket documentation
 * @since 0.0.0
 * @param {bigint} parentGasUsed - Gas used in parent block
 * @param {bigint} parentGasLimit - Gas limit of parent block
 * @param {bigint} parentBaseFee - Base fee of parent block (wei)
 * @returns {bigint} Next block's base fee (wei)
 * @throws {never}
 * @example
 * ```javascript
 * import * as FeeMarket from './primitives/FeeMarket/index.js';
 * // Block at target (50% full): base fee unchanged
 * const baseFee1 = FeeMarket.BaseFee(15_000_000n, 30_000_000n, 1_000_000_000n);
 * // baseFee1 === 1_000_000_000n
 * ```
 */
export function BaseFee(parentGasUsed, parentGasLimit, parentBaseFee) {
	// Target is 50% of gas limit (elasticity multiplier = 2)
	const parentGasTarget = parentGasLimit / Eip1559.ELASTICITY_MULTIPLIER;

	// Guard against division by zero when parentGasLimit < 2n
	if (parentGasTarget === 0n) {
		return parentBaseFee;
	}

	// At target: base fee stays same
	if (parentGasUsed === parentGasTarget) {
		return parentBaseFee;
	}

	if (parentGasUsed > parentGasTarget) {
		// Block used more than target: increase base fee
		const gasUsedDelta = parentGasUsed - parentGasTarget;
		// baseFee * delta / target / 8 (max 12.5% increase), at least 1 wei
		const baseFeeDelta =
			(parentBaseFee * gasUsedDelta) /
			parentGasTarget /
			Eip1559.BASE_FEE_CHANGE_DENOMINATOR;
		return parentBaseFee + (baseFeeDelta > 0n ? baseFeeDelta : 1n);
	}

	// Below target, the decrease can round down to zero.
	const gasUsedDelta = parentGasTarget - parentGasUsed;
	const baseFeeDelta =
		(parentBaseFee * gasUsedDelta) /
		parentGasTarget /
		Eip1559.BASE_FEE_CHANGE_DENOMINATOR;
	return parentBaseFee - baseFeeDelta;
}
