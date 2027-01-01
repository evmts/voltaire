/**
 * Validate adaptive range sizes before the first range is requested.
 *
 * A non-positive size never advances the cursor, so the backfill would loop
 * forever.
 *
 * @param {number} chunkSize
 * @param {number} minChunkSize
 * @throws {RangeError} If either size is not a positive safe integer
 */
export function validateChunkSizes(chunkSize, minChunkSize) {
	if (
		![chunkSize, minChunkSize].every((n) => Number.isSafeInteger(n) && n > 0)
	) {
		throw new RangeError("Chunk sizes must be positive safe integers");
	}
}
