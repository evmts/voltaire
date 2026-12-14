import { fromRpc } from "./fromRpc.js";

/**
 * Poll for transaction receipt
 *
 * @module primitives/Receipt/poll
 */

import { pollForReceipt as _pollForReceipt } from "../../utils/poll.js";

/**
 * @typedef {import('./ReceiptType.js').ReceiptType} ReceiptType
 */

/**
 * Poll options for receipt
 */
/** @typedef {{ interval?: number; timeout?: number; confirmations?: number }} PollReceiptOptions */

/**
 * Poll for a transaction receipt until it's available
 *
 * Uses exponential backoff and handles transient RPC errors gracefully.
 *
 * @param {string} txHash - Transaction hash to poll for
 * @param {{ request(args: { method: string; params?: unknown[] }): Promise<unknown> }} provider - EIP-1193 provider
 * @param {PollReceiptOptions} [options] - Polling options
 * @returns {Promise<ReceiptType>} Transaction receipt
 * @throws {Error} If timeout is reached before receipt is available
 *
 * @example
 * ```typescript
 * import { poll } from '@tevm/voltaire/Receipt';
 *
 * // Wait for transaction confirmation
 * const receipt = await poll(txHash, provider);
 * console.log(`Status: ${receipt.status}`);
 *
 * // With custom options
 * const receipt = await poll(txHash, provider, {
 *   interval: 2000,      // Poll every 2s
 *   timeout: 120000,     // Wait up to 2 minutes
 *   confirmations: 3     // Wait for 3 confirmations
 * });
 * ```
 */
export async function poll(txHash, provider, options = {}) {
	const { interval = 1000, timeout = 60000, confirmations = 1 } = options;

	/**
	 * @param {string} hash
	 * @returns {Promise<ReceiptType | null>}
	 */
	async function getReceipt(hash) {
		const result = await provider.request({
			method: "eth_getTransactionReceipt",
			params: [hash],
		});

		if (!result) return null;

		const receipt = /** @type {import("./fromRpc.js").RpcReceipt} */ (result);

		// Check confirmations if required
		if (confirmations > 1) {
			const latestBlock = await provider.request({
				method: "eth_blockNumber",
			});
			const currentBlock = BigInt(/** @type {string} */ (latestBlock));
			const receiptBlock = BigInt(receipt.blockNumber);
			const confirms = currentBlock - receiptBlock + 1n;

			if (confirms < BigInt(confirmations)) {
				return null; // Not enough confirmations yet
			}
		}

		return fromRpc(receipt);
	}

	return _pollForReceipt(txHash, getReceipt, { interval, timeout });
}
