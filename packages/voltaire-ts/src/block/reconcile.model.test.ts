/**
 * Bounded exhaustive model check of BlockStream reorg reconciliation.
 *
 * A model state is the tracked window, a path `low..tip` in a block tree. Its
 * one transition, `adopt`, needs a tracked proper ancestor. Production runs
 * from every reachable window, and a consumer replays its events. Consumer,
 * production window, and model must agree after every poll.
 *
 * Bounds: trees of up to 6 blocks, queues of 1 to 5, one failed fetch per poll,
 * and one provider switch between the head read and the range reads. The search
 * ends when no new window appears, so poll count is unbounded. This is a finite
 * check, not a general proof.
 *
 * Every script of three polls on one tree also runs through BlockStream.watch.
 */
import { describe, expect, it } from "vitest";
import type { TypedProvider } from "../provider/TypedProvider.js";
import { BlockStream } from "./BlockStream.js";
import type { BlockStreamEvent } from "./BlockStreamType.js";
import { BlockStreamAbortedError, UnrecoverableReorgError } from "./errors.js";
import { reconcileBlock } from "./reconcile.js";
import { toLightBlock } from "./toLightBlock.js";

/** The parent of each block. Block 0 is the root, with parent -1. */
type Tree = number[];
type Window = { low: number; tip: number };
type Event = BlockStreamEvent<"header">;
type Reconcile = (
	...args: Parameters<typeof reconcileBlock>
) => AsyncGenerator<Event>;

class FetchFailure extends Error {}

function check(condition: boolean, message: string) {
	if (!condition) throw new RangeError(message);
}

/** Blocks from the root to `tip`. */
function chainOf(tree: Tree, tip: number): number[] {
	const parent = tree[tip] ?? -1;
	return parent < 0 ? [tip] : [...chainOf(tree, parent), tip];
}

const heightOf = (tree: Tree, id: number) => chainOf(tree, id).length - 1;
const idOf = (hash: unknown) => Number(BigInt(String(hash))) - 1;
const hashOf = (id: number) => `0x${(id + 1).toString(16).padStart(64, "0")}`;
const keyOf = ({ low, tip }: Window) => `${low}..${tip}`;
const blockOf = (tree: Tree, id: number) => ({
	hash: hashOf(id),
	number: BigInt(heightOf(tree, id)),
	parentHash: hashOf(tree[id] ?? -1),
	timestamp: 0n,
});
const pathOf = (tree: Tree, { low, tip }: Window) =>
	chainOf(tree, tip).slice(heightOf(tree, low));

/**
 * The window after a poll on one chain, or undefined without a tracked ancestor.
 * Production also gives up when the head falls back to `low` itself. It may
 * recover that case instead without failing this check.
 */
function adopt(tree: Tree, queue: number, from: Window, head: number) {
	if (head === from.tip) return from;
	const chain = chainOf(tree, head);
	const first = chain[heightOf(tree, from.tip) + 1] ?? head;
	const older = chainOf(tree, first).slice(0, -1);
	if (!pathOf(tree, from).some((id) => older.includes(id))) return undefined;
	const low = Math.max(heightOf(tree, from.low), chain.length - queue);
	return { low: chain[low] ?? head, tip: head };
}

/** Follow the ReorgEvent contract: undo `removed`, then apply `added`. */
function replay(tree: Tree, chain: number[], event: Event) {
	const reorg = event.type === "reorg" ? event : undefined;
	for (const { hash } of reorg?.removed ?? []) {
		check(chain.pop() === idOf(hash), "removed block is not the tip");
	}
	const ancestor = reorg ? idOf(reorg.commonAncestor.hash) : chain.at(-1);
	check(chain.at(-1) === ancestor, "common ancestor is not the tip");
	for (const { hash } of event.type === "reorg" ? event.added : event.blocks) {
		check(chain.at(-1) === tree[idOf(hash)], "added block skips the tip");
		chain.push(idOf(hash));
	}
}

/** Poll production. `source` serves range reads, and fetch `failAt` fails. */
async function poll(
	reconcile: Reconcile,
	tree: Tree,
	queue: number,
	from: Window,
	head: number,
	source: number,
	failAt: number,
) {
	const chain = pathOf(tree, from);
	const tracked = chain.map((id) => toLightBlock(blockOf(tree, id)));
	const state = { unfinalizedBlocks: tracked };
	let fetches = 0;
	const read = (id: number) => blockOf(tree, id);
	const fetch = <T>(value: T) => {
		if (fetches++ === failAt) throw new FetchFailure();
		return value;
	};
	const helpers = {
		fetchBlocksInRange: async (start: bigint, end: bigint) => {
			check(end - start < BigInt(queue), "range read exceeds the queue");
			const ids = chainOf(tree, source).slice(Number(start), Number(end) + 1);
			return fetch(ids.map(read));
		},
		fetchParent: async (hash: string) => {
			const isTracked = heightOf(tree, idOf(hash)) >= heightOf(tree, from.low);
			check(isTracked, "parent read is below the window");
			return fetch(read(idOf(hash)));
		},
	};
	const opts = { maxQueuedBlocks: queue, signal: undefined };
	let outcome: "done" | "gaveUp" | "failed" = "done";
	try {
		const events = reconcile(state, read(head), 0n, helpers, opts);
		for await (const event of events) replay(tree, chain, event);
	} catch (error) {
		if (error instanceof UnrecoverableReorgError) outcome = "gaveUp";
		else if (error instanceof FetchFailure) outcome = "failed";
		else throw error;
	}
	const ids = state.unfinalizedBlocks.map(({ hash }) => idOf(hash));
	check(ids.length > 0 && ids.length <= queue, "window size is out of bounds");
	const isSuffix = ids.join() === chain.slice(-ids.length).join();
	check(isSuffix, "window differs from the replayed chain");
	const window = { low: ids[0] ?? -1, tip: ids.at(-1) ?? -1 };
	return { outcome, window, fetches };
}

/** Run one poll and require the model to allow its result. */
async function checkedPoll(...args: Parameters<typeof poll>) {
	const [, tree, queue, from, head, source] = args;
	const result = await poll(...args);
	const { outcome, window } = result;
	const first = heightOf(tree, from.tip) + 1;
	const gap = chainOf(tree, source).slice(first, heightOf(tree, head));
	const visited = [keyOf(from)];
	let model: Window | undefined = from;
	for (const block of [...gap, head]) {
		model = model && adopt(tree, queue, model, block);
		if (model) visited.push(keyOf(model));
	}
	const isLast = keyOf(window) === visited.at(-1);
	if (outcome === "done") {
		check(window.tip === head, "poll missed the head");
		check(!model || isLast, "window differs from the model");
	} else if (outcome === "gaveUp") {
		check(!model && isLast, "gave up on a tracked ancestor");
	} else {
		check(visited.includes(keyOf(window)), "failed fetch left a new window");
	}
	return result;
}

/** Every head, with every chain that can serve the gap below it. */
function readsFrom(tree: Tree, { tip }: Window) {
	const ids = [...tree.keys()];
	return ids.flatMap((head) => {
		const below = heightOf(tree, head) - 1;
		const others = ids.filter((id) => heightOf(tree, id) === below);
		const sources = below > heightOf(tree, tip) ? others : [head];
		return sources.map((source) => [head, source] as const);
	});
}

/** Breadth first, so a counterexample has as few polls as possible. */
async function explore(tree: Tree, queue: number, reconcile: Reconcile) {
	const count = { done: 0, gaveUp: 0, failed: 0 };
	const nodes = tree.map((_, id) => ({
		low: id,
		tip: id,
		trace: [`start ${id}`],
	}));
	const seen = new Set(nodes.map(keyOf));
	let trace: string[] = [];
	const visit = async (
		from: (typeof nodes)[number],
		head: number,
		source: number,
		failAt: number,
	) => {
		trace = [...from.trace, `head ${head} via ${source} fail ${failAt}`];
		const result = await checkedPoll(
			reconcile,
			tree,
			queue,
			from,
			head,
			source,
			failAt,
		);
		count[result.outcome]++;
		if (!seen.has(keyOf(result.window)))
			nodes.push({ ...result.window, trace });
		seen.add(keyOf(result.window));
		return result.fetches;
	};
	try {
		for (const from of nodes) {
			for (const [head, source] of readsFrom(tree, from)) {
				const fetches = await visit(from, head, source, -1);
				for (let i = 0; i < fetches; i++) await visit(from, head, source, i);
			}
		}
	} catch (error) {
		if (!(error instanceof RangeError)) throw error;
		return { count, windows: seen.size, found: [...trace, error.message] };
	}
	return { count, windows: seen.size, found: undefined };
}

describe("reconcileBlock refines the tracked window model", () => {
	let trees: Tree[] = [[-1]];
	const all = [...trees];
	while (all.length < 1 + 1 + 2 + 6 + 24 + 120) {
		trees = trees.flatMap((tree) => tree.map((_, parent) => [...tree, parent]));
		all.push(...trees);
	}

	it.each([1, 2, 3, 4, 5])(
		"holds in every state with a queue of %i",
		async (queue) => {
			const total = { done: 0, gaveUp: 0, failed: 0 };
			for (const tree of all) {
				const { count, windows, found } = await explore(
					tree,
					queue,
					reconcileBlock,
				);
				expect(found, tree.join()).toBeUndefined();
				// Every path of at most `queue` blocks is reachable.
				const paths = tree.map((_, id) =>
					Math.min(heightOf(tree, id) + 1, queue),
				);
				expect(windows).toBe(paths.reduce((sum, n) => sum + n, 0));
				total.done += count.done;
				total.gaveUp += count.gaveUp;
				total.failed += count.failed;
			}
			expect(Math.min(...Object.values(total))).toBeGreaterThan(0);
		},
	);

	// 0 - 1 - 2 and 0 - 3 - 4
	const fork = [-1, 0, 1, 0, 3];

	it("disables a head with no tracked ancestor", async () => {
		const from = { low: 1, tip: 2 };
		expect(adopt(fork, 3, from, 4)).toBeUndefined();
		const result = await poll(reconcileBlock, fork, 3, from, 4, 4, -1);
		expect(result).toMatchObject({ outcome: "gaveUp", window: from });
	});

	it("finds a shortest trace to a rollback that is not reported", async () => {
		const { found } = await explore(
			fork,
			3,
			async function* (state, block, ...rest) {
				const kept = state.unfinalizedBlocks.filter(
					(b) => b.number < block.number || b.hash === block.hash,
				);
				if (kept.length > 0) state.unfinalizedBlocks = kept;
				yield* reconcileBlock<"header">(state, block, ...rest);
			},
		);
		expect(found).toEqual([
			"start 0",
			"head 1 via 1 fail -1",
			"head 0 via 0 fail -1",
			"window differs from the replayed chain",
		]);
	});
});

describe("BlockStream.watch refines the tracked window model", () => {
	// 0 - 1 - 2 - 3, 1 - 4, and 0 - 5
	const tree = [-1, 0, 1, 2, 1, 0];
	/** A poll that fails. */
	const DOWN = -1;

	async function watch(script: number[]) {
		const abort = new AbortController();
		const chain = [tree[script[0] ?? 0] ?? -1];
		let turn = 0;
		let head = 0;
		const request = async (call: { method: string; params: string[] }) => {
			const key = call.params[0] ?? "";
			if (call.method === "eth_getBlockByHash") return blockOf(tree, idOf(key));
			if (call.method === "eth_getBlockByNumber") {
				return blockOf(tree, chainOf(tree, head)[Number(key)] ?? DOWN);
			}
			if (turn === script.length) abort.abort();
			head = script[turn++] ?? DOWN;
			if (head === DOWN) throw new Error("provider is down");
			return `0x${heightOf(tree, head).toString(16)}`;
		};
		const provider = { request } as unknown as TypedProvider;
		const events = BlockStream({ provider }).watch({
			maxQueuedBlocks: 3,
			pollingInterval: 1,
			retry: { maxRetries: 1 },
			signal: abort.signal,
		});
		try {
			for await (const event of events) replay(tree, chain, event);
		} catch (error) {
			return { tip: chain.at(-1), error };
		}
		return { tip: chain.at(-1), error: undefined };
	}

	it("matches the model after every script of three polls", async () => {
		const starts = [...tree.keys()];
		let scripts = starts.map((start) => [start]);
		for (let i = 0; i < 3; i++) {
			scripts = scripts.flatMap((script) =>
				[...starts, DOWN].map((entry) => [...script, entry]),
			);
		}
		expect(scripts).toHaveLength(6 * 7 ** 3);

		let gaveUp = 0;
		const verify = async (script: number[]) => {
			const { tip, error } = await watch(script);
			const heads = script.filter((entry) => entry !== DOWN);
			const start = heads[0] ?? 0;
			let model: Window | undefined = { low: start, tip: start };
			for (const head of heads) model = model && adopt(tree, 3, model, head);
			if (error instanceof UnrecoverableReorgError) {
				gaveUp++;
				expect(model, script.join()).toBeUndefined();
			} else {
				expect(error, script.join()).toBeInstanceOf(BlockStreamAbortedError);
				expect(tip, script.join()).toBe(heads.at(-1));
			}
		};
		await Promise.all(scripts.map(verify));
		expect(gaveUp).toBeGreaterThan(0);
		expect(gaveUp).toBeLessThan(scripts.length);
	});
});
