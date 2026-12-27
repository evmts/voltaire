/**
 * Reorg reconciliation helpers for BlockStream.
 * Extracted into small, testable functions (<=70 lines each).
 *
 * @module block/reconcile
 */

import * as Hex from "../primitives/Hex/index.js";
import {
	BlockStreamAbortedError,
	UnrecoverableReorgError,
} from "../stream/errors.js";
import { toLightBlock } from "./toLightBlock.js";

const ZERO_HASH = `0x${"0".repeat(64)}`;

/**
 * Normalize a block hash (string or Uint8Array) to lowercase 0x-prefixed hex.
 * @param {string | Uint8Array} hash
 * @returns {string}
 */
export function normalizeHashHex(hash) {
	if (typeof hash === "string") {
		return hash.toLowerCase();
	}
	return Hex.fromBytes(hash).toLowerCase();
}

/**
 * Extract block number as bigint from a raw RPC block or typed block.
 * @param {*} block
 * @returns {bigint}
 */
export function getBlockNumber(block) {
	const raw = block.header?.number ?? block.number;
	return typeof raw === "bigint" ? raw : BigInt(raw);
}

/**
 * Prune tracked unfinalized blocks to at most maxQueuedBlocks.
 * @param {{ unfinalizedBlocks: import('./BlockStreamType.js').LightBlock[] }} state
 * @param {number} maxQueuedBlocks
 */
export function pruneUnfinalized(state, maxQueuedBlocks) {
	if (state.unfinalizedBlocks.length > maxQueuedBlocks) {
		state.unfinalizedBlocks = state.unfinalizedBlocks.slice(-maxQueuedBlocks);
	}
}

/**
 * Walk backwards along newBlock's parentHash chain until matching a block in
 * state.unfinalizedBlocks WITHOUT destroying tracked history before a match is found.
 *
 * @param {{ unfinalizedBlocks: import('./BlockStreamType.js').LightBlock[] }} state
 * @param {*} newBlock
 * @param {(hash: string) => Promise<any>} fetchParent
 * @param {number} maxQueuedBlocks
 * @param {AbortSignal | undefined} signal
 * @returns {Promise<{ commonAncestor: import('./BlockStreamType.js').LightBlock; removed: import('./BlockStreamType.js').LightBlock[]; newChainBlocks: any[] }>}
 */
export async function findCommonAncestor(
	state,
	newBlock,
	fetchParent,
	maxQueuedBlocks,
	signal,
) {
	/** @type {any[]} */
	const newChainBlocks = [newBlock];
	let current = newBlock;

	while (true) {
		if (signal?.aborted) throw new BlockStreamAbortedError();

		const parentHashRaw = current.header?.parentHash ?? current.parentHash;
		const parentHashHex = normalizeHashHex(parentHashRaw);

		const matchIdx = state.unfinalizedBlocks.findIndex(
			(b) => normalizeHashHex(b.hash) === parentHashHex,
		);

		if (matchIdx !== -1) {
			const commonAncestor =
				/** @type {import('./BlockStreamType.js').LightBlock} */ (
					state.unfinalizedBlocks[matchIdx]
				);
			const removed = state.unfinalizedBlocks.slice(matchIdx + 1).reverse();
			state.unfinalizedBlocks = state.unfinalizedBlocks.slice(0, matchIdx + 1);
			return {
				commonAncestor,
				removed,
				newChainBlocks: newChainBlocks.reverse(),
			};
		}

		const oldestTracked = state.unfinalizedBlocks[0];
		const currentNum = getBlockNumber(current);
		if (
			!oldestTracked ||
			parentHashHex === ZERO_HASH ||
			currentNum <= oldestTracked.number ||
			newChainBlocks.length >= maxQueuedBlocks
		) {
			throw new UnrecoverableReorgError(
				BigInt(newChainBlocks.length),
				BigInt(state.unfinalizedBlocks.length),
			);
		}

		current = await fetchParent(parentHashHex);
		newChainBlocks.push(current);
	}
}

/**
 * Emit a reorg event and update tracked unfinalized chain state.
 * @param {{ unfinalizedBlocks: import('./BlockStreamType.js').LightBlock[] }} state
 * @param {*} block
 * @param {bigint} chainHead
 * @param {(hash: string) => Promise<any>} fetchParent
 * @param {number} maxQueuedBlocks
 * @param {AbortSignal | undefined} signal
 */
async function applyReorg(
	state,
	block,
	chainHead,
	fetchParent,
	maxQueuedBlocks,
	signal,
) {
	const { commonAncestor, removed, newChainBlocks } = await findCommonAncestor(
		state,
		block,
		fetchParent,
		maxQueuedBlocks,
		signal,
	);
	for (const b of newChainBlocks) {
		state.unfinalizedBlocks.push(toLightBlock(b));
	}
	pruneUnfinalized(state, maxQueuedBlocks);
	return {
		type: /** @type {const} */ ("reorg"),
		removed,
		added: newChainBlocks,
		commonAncestor,
		metadata: { chainHead },
	};
}

/**
 * Fill a gap `[start..end]` in bounded chunks and reconcile each missing block.
 * @template {import('./BlockStreamType.js').BlockInclude} TInclude
 * @param {{ unfinalizedBlocks: import('./BlockStreamType.js').LightBlock[] }} state
 * @param {bigint} start
 * @param {bigint} end
 * @param {bigint} chainHead
 * @param {{ fetchBlocksInRange: (from: bigint, to: bigint) => Promise<any[]>; fetchParent: (hash: string) => Promise<any> }} helpers
 * @param {{ maxQueuedBlocks: number; signal: AbortSignal | undefined }} opts
 * @returns {AsyncGenerator<import('./BlockStreamType.js').BlockStreamEvent<TInclude>>}
 */
async function* fillBlockGap(state, start, end, chainHead, helpers, opts) {
	let cursor = start;
	const step = BigInt(Math.max(1, opts.maxQueuedBlocks));
	while (cursor <= end) {
		const batchEnd = cursor + step - 1n > end ? end : cursor + step - 1n;
		const missing = await helpers.fetchBlocksInRange(cursor, batchEnd);
		for (const missingBlock of missing) {
			yield* reconcileBlock(state, missingBlock, chainHead, helpers, opts);
		}
		cursor = batchEnd + 1n;
	}
}

/**
 * Reconcile a newly fetched block into tracked state, yielding blocks or reorg events.
 * @template {import('./BlockStreamType.js').BlockInclude} TInclude
 * @param {{ unfinalizedBlocks: import('./BlockStreamType.js').LightBlock[] }} state
 * @param {*} block
 * @param {bigint} chainHead
 * @param {{
 *   fetchBlocksInRange: (from: bigint, to: bigint) => Promise<any[]>;
 *   fetchParent: (hash: string) => Promise<any>;
 * }} helpers
 * @param {{ maxQueuedBlocks: number; signal: AbortSignal | undefined }} opts
 * @returns {AsyncGenerator<import('./BlockStreamType.js').BlockStreamEvent<TInclude>>}
 */
export async function* reconcileBlock(state, block, chainHead, helpers, opts) {
	const latest = state.unfinalizedBlocks[state.unfinalizedBlocks.length - 1];
	if (!latest) throw new Error("No blocks tracked");

	const blockNumber = getBlockNumber(block);
	const blockHashHex = normalizeHashHex(block.hash);
	const latestHashHex = normalizeHashHex(latest.hash);

	// Case 1: Duplicate block
	if (latestHashHex === blockHashHex) return;

	// Case 2: Same-height or regression reorg
	if (blockNumber <= latest.number) {
		const ev = await applyReorg(
			state,
			block,
			chainHead,
			helpers.fetchParent,
			opts.maxQueuedBlocks,
			opts.signal,
		);
		yield/** @type {import('./BlockStreamType.js').ReorgEvent<TInclude>} */ (
			ev
		);
		return;
	}

	// Case 3: Gap fill (bounded in chunks of maxQueuedBlocks to prevent unbounded memory)
	if (blockNumber > latest.number + 1n) {
		yield* fillBlockGap(
			state,
			latest.number + 1n,
			blockNumber - 1n,
			chainHead,
			helpers,
			opts,
		);
		yield* reconcileBlock(state, block, chainHead, helpers, opts);
		return;
	}

	// Case 4: Parent hash mismatch at next height -> reorg
	const parentHashHex = normalizeHashHex(
		block.header?.parentHash ?? block.parentHash,
	);
	if (parentHashHex !== latestHashHex) {
		const ev = await applyReorg(
			state,
			block,
			chainHead,
			helpers.fetchParent,
			opts.maxQueuedBlocks,
			opts.signal,
		);
		yield/** @type {import('./BlockStreamType.js').ReorgEvent<TInclude>} */ (
			ev
		);
		return;
	}

	// Case 5: Normal extension
	state.unfinalizedBlocks.push(toLightBlock(block));
	pruneUnfinalized(state, opts.maxQueuedBlocks);
	yield/** @type {import('./BlockStreamType.js').BlocksEvent<TInclude>} */ ({
		type: "blocks",
		blocks: [block],
		metadata: { chainHead },
	});
}
