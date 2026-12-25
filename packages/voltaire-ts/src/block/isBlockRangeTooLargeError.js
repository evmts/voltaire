const RANGE_SIZE_MESSAGES = [
	"block range",
	"too large",
	"query returned more than",
];

/**
 * @param {unknown} error
 * @returns {{ message: string, code: unknown }}
 */
function readError(error) {
	if (!error || typeof error !== "object") return { message: "", code: null };
	return {
		message:
			"message" in error && typeof error.message === "string"
				? error.message.toLowerCase()
				: "",
		code: "code" in error ? error.code : undefined,
	};
}

/**
 * Check if error indicates block range is too large
 * @param {unknown} error
 * @returns {boolean}
 */
export function isBlockRangeTooLargeError(error) {
	const { message, code } = readError(error);
	return (
		RANGE_SIZE_MESSAGES.some((text) => message.includes(text)) ||
		message.includes("limit exceeded") ||
		code === -32005
	);
}

/**
 * Check if a limit error may be a request rate limit instead of a range limit.
 *
 * Providers use -32005 and "limit exceeded" for both. Only a message that names
 * the range or result size rules out a rate limit.
 *
 * @param {unknown} error
 * @returns {boolean}
 */
export function isPossibleRateLimitError(error) {
	const { message } = readError(error);
	return (
		isBlockRangeTooLargeError(error) &&
		!RANGE_SIZE_MESSAGES.some((text) => message.includes(text))
	);
}
