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
export function validateChunkSizes(chunkSize: number, minChunkSize: number): void;
//# sourceMappingURL=validateChunkSizes.d.ts.map