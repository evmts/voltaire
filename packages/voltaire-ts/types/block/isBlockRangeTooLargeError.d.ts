/**
 * Check if error indicates block range is too large
 * @param {unknown} error
 * @returns {boolean}
 */
export function isBlockRangeTooLargeError(error: unknown): boolean;
/**
 * Check if a limit error may be a request rate limit instead of a range limit.
 *
 * Providers use -32005 and "limit exceeded" for both. Only a message that names
 * the range or result size rules out a rate limit.
 *
 * @param {unknown} error
 * @returns {boolean}
 */
export function isPossibleRateLimitError(error: unknown): boolean;
//# sourceMappingURL=isBlockRangeTooLargeError.d.ts.map