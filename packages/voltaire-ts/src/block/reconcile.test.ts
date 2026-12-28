/**
 * Unit tests for BlockStream reorg reconciliation.
 *
 * `BlockStream.watch` swallows transient errors and reconciles again on the next
 * poll. Tracked history therefore has to survive every failure, otherwise the
 * consumer is never told to undo blocks that left the canonical chain.
 */

import { describe, expect, it, vi } from "vitest";
import * as Hex from "../primitives/Hex/index.js";
import {
	BlockStreamAbortedError,
	UnrecoverableReorgError,
} from "../stream/errors.js";
import type { BlockStreamEvent, LightBlock } from "./BlockStreamType.js";
import { reconcileBlock } from "./reconcile.js";
import { toLightBlock } from "./toLightBlock.js";

interface RawBlock {
	number: string;
	hash: string;
	parentHash: string;
	timestamp: string;
}

type Helpers = Parameters<typeof reconcileBlock>[3];

/** Hash that encodes the height and a two hex digit branch tag. */
function hashOf(height: number, branch: string): string {
	return `0x${(height.toString(16) + branch).padStart(64, "0")}`;
}

/** Raw JSON-RPC block on `branch` whose parent sits on `parentBranch`. */
function rawBlock(
	height: number,
	branch: string,
	parentBranch = branch,
): RawBlock {
	return {
		number: `0x${height.toString(16)}`,
		hash: hashOf(height, branch),
		parentHash: hashOf(height - 1, parentBranch),
		timestamp: `0x${(1_700_000_000 + height * 12).toString(16)}`,
	};
}

/** Consecutive blocks `from..to` on one branch, forking off `parentBranch`. */
function branchOf(
	from: number,
	to: number,
	branch: string,
	parentBranch = branch,
): RawBlock[] {
	return Array.from({ length: to - from + 1 }, (_, i) =>
		rawBlock(from + i, branch, i === 0 ? parentBranch : branch),
	);
}

function track(blocks: readonly unknown[]): {
	unfinalizedBlocks: LightBlock[];
} {
	return { unfinalizedBlocks: blocks.map(toLightBlock) };
}

/** Helpers that serve `blocks` by hash and by height, like a JSON-RPC node. */
function serve(blocks: readonly RawBlock[]) {
	return {
		fetchParent: vi.fn<Helpers["fetchParent"]>(async (hash) => {
			const found = blocks.find((b) => b.hash === hash);
			if (!found) throw new Error(`Block ${hash} not found`);
			return found;
		}),
		fetchBlocksInRange: vi.fn<Helpers["fetchBlocksInRange"]>(async (from, to) =>
			blocks.filter((b) => BigInt(b.number) >= from && BigInt(b.number) <= to),
		),
	};
}

const hashes = (blocks: readonly unknown[]) =>
	blocks.map((b) => String((b as { hash: unknown }).hash));

function summarize(event: BlockStreamEvent<"header">) {
	if (event.type === "blocks") return { blocks: hashes(event.blocks) };
	return {
		removed: hashes(event.removed),
		added: hashes(event.added),
		commonAncestor: String(event.commonAncestor.hash),
	};
}

/** Reconcile `block`, recording events even when the generator later throws. */
async function reconcile(
	state: { unfinalizedBlocks: LightBlock[] },
	block: unknown,
	helpers: Helpers,
	maxQueuedBlocks = 50,
	signal?: AbortSignal,
) {
	const events: ReturnType<typeof summarize>[] = [];
	let error: unknown;
	try {
		for await (const event of reconcileBlock<"header">(
			state,
			block,
			200n,
			helpers,
			{ maxQueuedBlocks, signal },
		)) {
			expect(event.metadata).toEqual({ chainHead: 200n });
			events.push(summarize(event));
		}
	} catch (thrown) {
		error = thrown;
	}
	return { events, error };
}

describe("reconcileBlock failed ancestor walk", () => {
	const ancestor = rawBlock(99, "aa");
	const oldChain = branchOf(100, 102, "aa");
	const newChain = branchOf(100, 102, "bb", "aa");
	const newHead = rawBlock(102, "bb");

	it("keeps tracked history so the retry still reports every removed block", async () => {
		const state = track([ancestor, ...oldChain]);
		const helpers = serve(newChain);
		helpers.fetchParent
			.mockResolvedValueOnce(newChain[1])
			.mockRejectedValueOnce(new Error("socket hang up"));

		const failed = await reconcile(state, newHead, helpers);
		expect(failed.error).toEqual(new Error("socket hang up"));
		expect(failed.events).toEqual([]);
		expect(hashes(state.unfinalizedBlocks)).toEqual(
			hashes([ancestor, ...oldChain]),
		);

		const retried = await reconcile(state, newHead, helpers);
		expect(retried.error).toBeUndefined();
		expect(retried.events).toEqual([
			{
				removed: [hashOf(102, "aa"), hashOf(101, "aa"), hashOf(100, "aa")],
				added: [hashOf(100, "bb"), hashOf(101, "bb"), hashOf(102, "bb")],
				commonAncestor: ancestor.hash,
			},
		]);
		expect(hashes(state.unfinalizedBlocks)).toEqual(
			hashes([ancestor, ...newChain]),
		);
	});

	it("stops walking when aborted during a parent fetch", async () => {
		const state = track([ancestor, ...oldChain]);
		const helpers = serve(newChain);
		const controller = new AbortController();
		helpers.fetchParent.mockImplementationOnce(async () => {
			controller.abort();
			return newChain[1];
		});

		const { events, error } = await reconcile(
			state,
			newHead,
			helpers,
			50,
			controller.signal,
		);

		expect(error).toBeInstanceOf(BlockStreamAbortedError);
		expect(events).toEqual([]);
		expect(helpers.fetchParent).toHaveBeenCalledTimes(1);
		expect(hashes(state.unfinalizedBlocks)).toEqual(
			hashes([ancestor, ...oldChain]),
		);
	});
});

describe("reconcileBlock reorg depth limits", () => {
	it("gives up at the oldest tracked height without fetching past it", async () => {
		const oldChain = branchOf(100, 102, "aa");
		const state = track(oldChain);
		const helpers = serve(branchOf(95, 102, "bb"));

		const { events, error } = await reconcile(
			state,
			rawBlock(102, "bb"),
			helpers,
		);

		expect(error).toBeInstanceOf(UnrecoverableReorgError);
		expect(error).toMatchObject({ reorgDepth: 3n, trackedDepth: 3n });
		expect(events).toEqual([]);
		expect(helpers.fetchParent.mock.calls).toEqual([
			[hashOf(101, "bb")],
			[hashOf(100, "bb")],
		]);
		expect(hashes(state.unfinalizedBlocks)).toEqual(hashes(oldChain));
	});

	it("accepts a replacement chain exactly maxQueuedBlocks long and prunes to it", async () => {
		const state = track(branchOf(102, 104, "aa"));
		const newChain = branchOf(103, 105, "bb", "aa");

		const { events, error } = await reconcile(
			state,
			rawBlock(105, "bb"),
			serve(newChain),
			3,
		);

		expect(error).toBeUndefined();
		expect(events).toEqual([
			{
				removed: [hashOf(104, "aa"), hashOf(103, "aa")],
				added: hashes(newChain),
				commonAncestor: hashOf(102, "aa"),
			},
		]);
		expect(hashes(state.unfinalizedBlocks)).toEqual(hashes(newChain));
	});

	it("rejects a replacement chain one block longer than maxQueuedBlocks", async () => {
		const oldChain = branchOf(101, 104, "aa");
		const state = track(oldChain);
		const helpers = serve(branchOf(102, 105, "bb", "aa"));

		const { events, error } = await reconcile(
			state,
			rawBlock(105, "bb"),
			helpers,
			3,
		);

		expect(error).toBeInstanceOf(UnrecoverableReorgError);
		expect(events).toEqual([]);
		expect(helpers.fetchParent).toHaveBeenCalledTimes(2);
		expect(hashes(state.unfinalizedBlocks)).toEqual(hashes(oldChain));
	});
});

describe("reconcileBlock gap filling", () => {
	it("requests one bounded batch at a time as the consumer advances", async () => {
		const chain = branchOf(100, 108, "aa");
		const state = track(chain.slice(0, 1));
		const helpers = serve(chain);
		const batches: number[] = [];
		for await (const event of reconcileBlock<"header">(
			state,
			chain[8],
			108n,
			helpers,
			{ maxQueuedBlocks: 3, signal: undefined },
		)) {
			expect(event).toMatchObject({
				type: "blocks",
				blocks: [chain[batches.length + 1]],
			});
			batches.push(helpers.fetchBlocksInRange.mock.calls.length);
		}

		expect(batches).toEqual([1, 1, 1, 2, 2, 2, 3, 3]);
		expect(helpers.fetchBlocksInRange.mock.calls).toEqual([
			[101n, 103n],
			[104n, 106n],
			[107n, 107n],
		]);
		expect(hashes(state.unfinalizedBlocks)).toEqual(hashes(chain.slice(-3)));
	});

	it("resumes after the last delivered block when a later batch fails", async () => {
		const chain = branchOf(100, 106, "aa");
		const state = track(chain.slice(0, 1));
		const helpers = serve(chain);
		helpers.fetchBlocksInRange
			.mockResolvedValueOnce(chain.slice(1, 4))
			.mockRejectedValueOnce(new Error("rate limited"));

		const failed = await reconcile(state, chain[6], helpers, 3);
		expect(failed.error).toEqual(new Error("rate limited"));
		expect(failed.events).toEqual(
			chain.slice(1, 4).map((b) => ({ blocks: [b.hash] })),
		);

		const retried = await reconcile(state, chain[6], helpers, 3);
		expect(retried.error).toBeUndefined();
		expect(retried.events).toEqual(
			chain.slice(4).map((b) => ({ blocks: [b.hash] })),
		);
		expect(helpers.fetchBlocksInRange).toHaveBeenLastCalledWith(104n, 105n);
	});

	it("reports a reorg found inside the gap before the blocks above it", async () => {
		const state = track([rawBlock(99, "aa"), rawBlock(100, "aa")]);
		const newChain = branchOf(100, 103, "bb", "aa");

		expect(await reconcile(state, newChain[3], serve(newChain))).toEqual({
			error: undefined,
			events: [
				{
					removed: [hashOf(100, "aa")],
					added: [hashOf(100, "bb"), hashOf(101, "bb")],
					commonAncestor: hashOf(99, "aa"),
				},
				{ blocks: [hashOf(102, "bb")] },
				{ blocks: [hashOf(103, "bb")] },
			],
		});
	});
});

describe("reconcileBlock representations", () => {
	it("matches byte hashes against hex hashes of any case", async () => {
		const parent = rawBlock(100, "aa");
		const state = track([
			{
				header: {
					number: 100n,
					parentHash: Hex.toBytes(parent.parentHash),
					timestamp: 1n,
				},
				hash: Hex.toBytes(parent.hash),
			},
		]);
		const helpers = serve([]);
		const upper = `0x${parent.hash.slice(2).toUpperCase()}`;
		const child = { ...rawBlock(101, "aa"), parentHash: upper };

		expect(await reconcile(state, { ...parent, hash: upper }, helpers)).toEqual(
			{ events: [], error: undefined },
		);
		expect(await reconcile(state, child, helpers)).toEqual({
			events: [{ blocks: [child.hash] }],
			error: undefined,
		});
	});
});

describe("reconcileBlock event replay", () => {
	/** Deterministic linear congruential generator returning `0..bound-1`. */
	function seededRandom(seed: number) {
		let value = seed;
		return (bound: number) => {
			value = (Math.imul(value, 1_103_515_245) + 12_345) & 0x7fffffff;
			return (value >>> 16) % bound;
		};
	}

	/** Undo, then apply one event, checking every block links to the tip. */
	function replay(
		consumer: string[],
		event: ReturnType<typeof summarize>,
		at: string,
	) {
		for (const hash of event.removed ?? [])
			expect(consumer.pop(), at).toBe(hash);
		if (event.commonAncestor)
			expect(consumer.at(-1), at).toBe(event.commonAncestor);
		consumer.push(...(event.added ?? event.blocks ?? []));
	}

	it("keeps a consumer on the canonical chain across seeded fork sequences", async () => {
		let reorgs = 0;
		for (let seed = 1; seed <= 25; seed++) {
			const random = seededRandom(seed);
			let chain = [rawBlock(100, "00")];
			const state = track(chain);
			const consumer = hashes(chain);
			for (let step = 1; step <= 40; step++) {
				// Replace up to three tracked blocks, then mine one to six new ones.
				const depth = Math.min(random(4), state.unfinalizedBlocks.length - 1);
				chain = chain.slice(0, chain.length - depth);
				for (let mined = 1 + random(6); mined > 0; mined--) {
					const next = rawBlock(
						100 + chain.length,
						step.toString(16).padStart(2, "0"),
					);
					chain.push({ ...next, parentHash: chain.at(-1)?.hash ?? "" });
				}
				const { events, error } = await reconcile(
					state,
					chain.at(-1),
					serve(chain),
					8,
				);
				const at = `seed ${seed} step ${step}`;
				expect(error, at).toBeUndefined();
				for (const event of events) replay(consumer, event, at);
				reorgs += events.filter((e) => e.removed).length;
				expect(consumer, at).toEqual(hashes(chain));
				expect(hashes(state.unfinalizedBlocks), at).toEqual(
					consumer.slice(-state.unfinalizedBlocks.length),
				);
			}
		}
		expect(reorgs).toBeGreaterThan(300);
	});
});
