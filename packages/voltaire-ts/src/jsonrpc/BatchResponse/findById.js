/**
 * Cached O(1) id lookup tables keyed by BatchResponse array reference.
 *
 * @type {WeakMap<import('./BatchResponseType.js').BatchResponseType, Map<string | number | null, import('../JsonRpcResponse/JsonRpcResponseType.js').JsonRpcResponseType>>}
 */
const batchIndexCache = new WeakMap();

/**
 * Find response by id in batch (O(1) amortized via WeakMap index)
 *
 * @param {import('./BatchResponseType.js').BatchResponseType} batch - Batch response
 * @returns {(id: string | number | null) => import('../JsonRpcResponse/JsonRpcResponseType.js').JsonRpcResponseType | undefined} Function that takes an id and returns matching response or undefined
 *
 * @example
 * ```typescript
 * const batch = BatchResponse.from([
 *   { id: 1, result: "0x123" },
 *   { id: 2, result: "0x456" }
 * ]);
 * const res = BatchResponse.findById(batch)(1);
 * // { id: 1, result: "0x123" }
 * ```
 */
export function findById(batch) {
	let index = batchIndexCache.get(batch);
	if (!index) {
		index = new Map();
		for (const res of batch) {
			if (!index.has(res.id)) {
				index.set(res.id, res);
			}
		}
		batchIndexCache.set(batch, index);
	}
	const lookup = index;
	return /** @param {string | number | null} id */ (id) => lookup.get(id);
}
