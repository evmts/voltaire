/**
 * @typedef {import('./TransactionStreamType.js').PendingTransaction} PendingTransaction
 * @typedef {import('./TransactionStreamType.js').TransactionFilter} TransactionFilter
 */

import { hexToBytes } from "./hexToBytes.js";

/**
 * @typedef {object} NormalizedTransactionFilter
 * @property {Uint8Array} [from]
 * @property {Uint8Array} [to]
 * @property {Uint8Array} [methodId]
 * @property {bigint} [minValue]
 * @property {bigint} [maxValue]
 */

/**
 * Byte-wise equality comparison without allocating hex strings.
 * @param {Uint8Array} a
 * @param {Uint8Array} b
 * @param {number} [len]
 * @returns {boolean}
 */
function bytesEqual(a, b, len = a.length) {
	if (a.length < len || b.length < len) return false;
	if (len === a.length && a.length !== b.length) return false;
	for (let i = 0; i < len; i++) {
		if (a[i] !== b[i]) return false;
	}
	return true;
}

/**
 * Pre-normalize filter hex fields once before iterating transactions.
 * @param {TransactionFilter | NormalizedTransactionFilter | undefined} filter
 * @returns {NormalizedTransactionFilter | undefined}
 */
export function normalizeFilter(filter) {
	if (!filter) return undefined;
	return {
		from:
			typeof filter.from === "string" ? hexToBytes(filter.from) : filter.from,
		to: typeof filter.to === "string" ? hexToBytes(filter.to) : filter.to,
		methodId:
			typeof filter.methodId === "string"
				? hexToBytes(filter.methodId)
				: filter.methodId,
		minValue: filter.minValue,
		maxValue: filter.maxValue,
	};
}

/**
 * Check if transaction matches filter
 * @param {PendingTransaction} tx
 * @param {TransactionFilter | NormalizedTransactionFilter | undefined} filter
 * @returns {boolean}
 */
export function matchesFilter(tx, filter) {
	if (!filter) return true;

	if (filter.from) {
		const target =
			typeof filter.from === "string" ? hexToBytes(filter.from) : filter.from;
		if (!bytesEqual(tx.from, target)) return false;
	}

	if (filter.to) {
		if (!tx.to) return false;
		const target =
			typeof filter.to === "string" ? hexToBytes(filter.to) : filter.to;
		if (!bytesEqual(tx.to, target)) return false;
	}

	if (filter.methodId) {
		const target =
			typeof filter.methodId === "string"
				? hexToBytes(filter.methodId)
				: filter.methodId;
		if (
			tx.input.length < target.length ||
			!bytesEqual(tx.input, target, target.length)
		) {
			return false;
		}
	}

	if (filter.minValue !== undefined && tx.value < filter.minValue) return false;
	if (filter.maxValue !== undefined && tx.value > filter.maxValue) return false;

	return true;
}
