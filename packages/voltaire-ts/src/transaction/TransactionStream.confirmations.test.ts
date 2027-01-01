/**
 * TransactionStream against a node whose chain moves between polls.
 *
 * Callers use `confirmations` to decide when a payment is final, so these
 * tests drive a small in-memory chain (new heads, reorgs, flaky RPC) and check
 * what reaches the consumer, and at which chain head.
 */

import { describe, expect, it } from "vitest";
import type { TypedProvider } from "../provider/TypedProvider.js";
import { TransactionStream } from "./TransactionStream.js";
import type { TransactionStreamEvent } from "./TransactionStreamType.js";

const retry = { maxRetries: 2, initialDelay: 0, maxDelay: 0 };
const pollingInterval = 0;
const sender = `0x${"11".repeat(20)}`;
const recipient = `0x${"22".repeat(20)}`;

const word = (n: number) => `0x${n.toString(16).padStart(64, "0")}` as const;
const quantity = (n: number) => `0x${n.toString(16)}`;
const idOf = (bytes: Uint8Array) =>
	Number(`0x${Buffer.from(bytes).toString("hex")}`);

const rpcError = (code: number, message: string) =>
	Object.assign(new Error(message), { code });

interface Block {
	hash: number;
	txs: number[];
}

/**
 * In-memory JSON-RPC node. Transactions and block hashes are small numbers,
 * rendered as 32-byte words on the wire. `onPoll` runs before each head read,
 * which is where a test advances or reorganizes the chain.
 */
class ScriptedNode {
	head = 0;
	readonly blocks = new Map<number, Block>();
	readonly mempool = new Set<number>();
	readonly calls: string[] = [];
	polls = 0;
	onPoll: (poll: number) => void = () => {};
	/** Return an error to fail this call, or undefined to serve it. */
	fail: (method: string, params: unknown[]) => Error | undefined = () =>
		undefined;

	mine(number: number, hash: number, txs: number[] = []) {
		this.blocks.set(number, { hash, txs });
		this.head = Math.max(this.head, number);
		for (const tx of txs) this.mempool.delete(tx);
	}

	count(method: string) {
		return this.calls.filter((call) => call === method).length;
	}

	get provider() {
		return {
			request: async (args: { method: string; params?: unknown[] }) =>
				this.serve(args.method, args.params ?? []),
		} as unknown as TypedProvider;
	}

	private serve(method: string, params: unknown[]) {
		this.calls.push(method);
		if (method === "eth_blockNumber") this.onPoll(++this.polls);
		const failure = this.fail(method, params);
		if (failure) throw failure;
		switch (method) {
			case "eth_blockNumber":
				return quantity(this.head);
			case "eth_getBlockByNumber": {
				const number = Number(params[0]);
				const block = this.blocks.get(number);
				if (!block || number > this.head) return null;
				return {
					number: quantity(number),
					hash: word(block.hash),
					transactions: block.txs.map((tx) => this.transaction(tx)),
				};
			}
			case "eth_getBlockReceipts": {
				const block = [...this.blocks.values()].find(
					({ hash }) => word(hash) === params[0],
				);
				return block?.txs.map((tx) => this.receipt(tx)) ?? null;
			}
			case "eth_getTransactionByHash":
				return this.transaction(Number(params[0]));
			case "eth_getTransactionReceipt":
				return this.receipt(Number(params[0]));
			default:
				throw rpcError(-32601, `unexpected method ${method}`);
		}
	}

	private locate(tx: number) {
		for (const [number, { hash, txs }] of this.blocks) {
			const index = txs.indexOf(tx);
			if (index >= 0 && number <= this.head) {
				return {
					blockNumber: quantity(number),
					blockHash: word(hash),
					transactionIndex: quantity(index),
				};
			}
		}
		return undefined;
	}

	private transaction(tx: number) {
		const location = this.locate(tx);
		if (!location && !this.mempool.has(tx)) return null;
		return {
			hash: word(tx),
			from: sender,
			to: recipient,
			input: "0x",
			gas: "0x5208",
			nonce: "0x0",
			value: "0x1",
			type: "0x2",
			...(location ?? {
				blockNumber: null,
				blockHash: null,
				transactionIndex: null,
			}),
		};
	}

	receipt(tx: number) {
		const location = this.locate(tx);
		if (!location) return null;
		return {
			transactionHash: word(tx),
			...location,
			from: sender,
			to: recipient,
			cumulativeGasUsed: "0x5208",
			// Distinct per transaction, so a swapped receipt is visible.
			gasUsed: quantity(21_000 + tx),
			effectiveGasPrice: "0x1",
			contractAddress: null,
			logs: [],
			logsBloom: `0x${"00".repeat(256)}`,
			status: "0x1",
			type: "0x2",
		};
	}
}

/** What the consumer can act on, flattened for comparison. */
function summarize(event: TransactionStreamEvent) {
	const at = Number(event.metadata.chainHead);
	if (event.type === "dropped") {
		return { type: event.type, tx: idOf(event.hash), at, reason: event.reason };
	}
	const tx = idOf(event.transaction.hash);
	if (event.type === "pending") return { type: event.type, tx, at };
	const { blockNumber, blockHash, receipt } = event.transaction;
	return {
		type: event.type,
		tx,
		at,
		block: Number(blockNumber),
		blockHash: idOf(blockHash),
		gasUsed: Number(receipt.gasUsed),
	};
}

const confirmed = (
	tx: number,
	block: number,
	blockHash: number,
	at: number,
) => ({
	type: "confirmed",
	tx,
	at,
	block,
	blockHash,
	gasUsed: 21_000 + tx,
});

/** Stops a stream that would otherwise poll forever, so tests fail on content. */
const giveUp = () => AbortSignal.timeout(2_000);

async function collect(
	stream: AsyncGenerator<TransactionStreamEvent>,
	limit: number,
) {
	const events = [];
	for await (const event of stream) {
		events.push(summarize(event));
		if (events.length === limit) break;
	}
	return events;
}

describe("watchConfirmed confirmation depth", () => {
	it("releases each block only once it is `confirmations` deep, without gaps or repeats", async () => {
		const node = new ScriptedNode();
		for (let n = 9; n <= 14; n++) node.mine(n, 0xb00 + n, [n]);
		// The head stalls, then jumps several blocks between two polls.
		const heads = [10, 11, 11, 14, 14, 15, 16];
		node.mine(15, 0xb0f);
		node.mine(16, 0xb10);
		node.onPoll = (poll) => {
			node.head = heads[Math.min(poll, heads.length) - 1] as number;
		};

		const events = await collect(
			TransactionStream({ provider: node.provider }).watchConfirmed({
				fromBlock: 9n,
				confirmations: 3,
				pollingInterval,
				retry,
				signal: giveUp(),
			}),
			6,
		);

		expect(events).toEqual([
			confirmed(9, 9, 0xb09, 11),
			confirmed(10, 10, 0xb0a, 14),
			confirmed(11, 11, 0xb0b, 14),
			confirmed(12, 12, 0xb0c, 14),
			confirmed(13, 13, 0xb0d, 15),
			confirmed(14, 14, 0xb0e, 16),
		]);
	});

	it("never reports a transaction reorged out before reaching the required depth", async () => {
		const node = new ScriptedNode();
		const orphan = 0xa1;
		const survivor = 0xa2;
		node.mine(10, 0xb0a, [orphan]);
		node.onPoll = (poll) => {
			if (poll === 2) node.mine(11, 0xb0b);
			if (poll === 3) {
				// Blocks 10 and 11 are replaced by a longer branch.
				node.mine(10, 0xc0a, [survivor]);
				node.mine(11, 0xc0b);
				node.mine(12, 0xc0c);
			}
		};

		const events = await collect(
			TransactionStream({ provider: node.provider }).watchConfirmed({
				confirmations: 3,
				pollingInterval,
				retry,
				signal: giveUp(),
			}),
			1,
		);

		expect(events).toEqual([confirmed(survivor, 10, 0xc0a, 12)]);
	});

	it("resumes at the block that failed after transient head and block errors", async () => {
		const node = new ScriptedNode();
		for (let n = 1; n <= 3; n++) node.mine(n, 0xb00 + n, [n]);
		let headFailures = 1;
		let blockFailures = 2;
		node.fail = (method, params) => {
			if (method === "eth_blockNumber" && headFailures-- > 0) {
				return new Error("socket hang up");
			}
			if (
				method === "eth_getBlockByNumber" &&
				params[0] === "0x2" &&
				blockFailures-- > 0
			) {
				return rpcError(-32005, "rate limited");
			}
			return undefined;
		};

		const events = await collect(
			TransactionStream({ provider: node.provider }).watchConfirmed({
				fromBlock: 1n,
				pollingInterval,
				retry,
				signal: giveUp(),
			}),
			3,
		);

		expect(events).toEqual([
			confirmed(1, 1, 0xb01, 3),
			confirmed(2, 2, 0xb02, 3),
			confirmed(3, 3, 0xb03, 3),
		]);
	});

	it("re-reads the block when a reorg lands between the block and its receipts", async () => {
		const node = new ScriptedNode();
		const orphan = 0xa1;
		const survivor = 0xa2;
		node.mine(10, 0xb0a, [orphan]);
		let reorged = false;
		node.fail = (method) => {
			if (method === "eth_getBlockReceipts" && !reorged) {
				reorged = true;
				node.mine(10, 0xc0a, [survivor]);
			}
			return undefined;
		};

		const events = await collect(
			TransactionStream({ provider: node.provider }).watchConfirmed({
				pollingInterval,
				retry,
				signal: giveUp(),
			}),
			1,
		);

		expect(events).toEqual([confirmed(survivor, 10, 0xc0a, 10)]);
	});
});

describe("watchConfirmed receipt sources", () => {
	const watchTwoBlocks = (node: ScriptedNode) => {
		node.mine(1, 0xb01, [0xa1, 0xa2]);
		node.mine(2, 0xb02, [0xa3, 0xa4]);
		return collect(
			TransactionStream({ provider: node.provider }).watchConfirmed({
				fromBlock: 1n,
				pollingInterval,
				retry,
				signal: giveUp(),
			}),
			4,
		);
	};
	const bothBlocks = [
		confirmed(0xa1, 1, 0xb01, 2),
		confirmed(0xa2, 1, 0xb01, 2),
		confirmed(0xa3, 2, 0xb02, 2),
		confirmed(0xa4, 2, 0xb02, 2),
	];

	it("pairs batched receipts with transactions by hash, not by position", async () => {
		const node = new ScriptedNode();
		const { request } = node.provider;
		const provider = {
			request: async (args: Parameters<typeof request>[0]) => {
				const result = await request(args);
				return args.method === "eth_getBlockReceipts"
					? [...(result as unknown[])].reverse()
					: result;
			},
		} as unknown as TypedProvider;
		node.mine(1, 0xb01, [0xa1, 0xa2, 0xa3]);

		const events = await collect(
			TransactionStream({ provider }).watchConfirmed({
				fromBlock: 1n,
				pollingInterval,
				retry,
				signal: giveUp(),
			}),
			3,
		);

		expect(events).toEqual([
			confirmed(0xa1, 1, 0xb01, 1),
			confirmed(0xa2, 1, 0xb01, 1),
			confirmed(0xa3, 1, 0xb01, 1),
		]);
		// The batch was complete, so no per-transaction request was needed.
		expect(node.count("eth_getTransactionReceipt")).toBe(0);
	});

	it("falls back to single receipts on nodes without eth_getBlockReceipts and stops probing", async () => {
		const node = new ScriptedNode();
		node.fail = (method) =>
			method === "eth_getBlockReceipts"
				? rpcError(-32601, "the method does not exist")
				: undefined;

		expect(await watchTwoBlocks(node)).toEqual(bothBlocks);
		expect(node.count("eth_getBlockReceipts")).toBe(1);
		expect(node.count("eth_getTransactionReceipt")).toBe(4);
	});

	it("keeps using batched receipts after a transient batch failure", async () => {
		const node = new ScriptedNode();
		let failures = 1;
		node.fail = (method) =>
			method === "eth_getBlockReceipts" && failures-- > 0
				? rpcError(-32005, "rate limited")
				: undefined;

		expect(await watchTwoBlocks(node)).toEqual(bothBlocks);
		expect(node.count("eth_getBlockReceipts")).toBe(2);
		// Only the first block needed the fallback.
		expect(node.count("eth_getTransactionReceipt")).toBe(2);
	});
});

describe("track across chain changes", () => {
	const tx = 0xa1;
	const track = (node: ScriptedNode, limit: number) =>
		collect(
			TransactionStream({ provider: node.provider }).track(word(tx), {
				confirmations: 3,
				pollingInterval,
				signal: giveUp(),
			}),
			limit,
		);

	it("restarts the confirmation count when a reorg re-mines the transaction", async () => {
		const node = new ScriptedNode();
		const steps = [
			() => {
				node.head = 10;
				node.mempool.add(tx);
			},
			() => node.mine(11, 0xb0b, [tx]),
			() => node.mine(12, 0xb0c),
			() => {
				// Reorg: the transaction returns to the mempool.
				node.mine(11, 0xc0b);
				node.mine(12, 0xc0c);
				node.mine(13, 0xc0d);
				node.mempool.add(tx);
			},
			() => node.mine(14, 0xc0e, [tx]),
			() => node.mine(15, 0xc0f),
			() => node.mine(16, 0xc10),
		];
		node.onPoll = (poll) => steps[poll - 1]?.();

		expect(await track(node, 3)).toEqual([
			{ type: "pending", tx, at: 10 },
			confirmed(tx, 14, 0xc0e, 16),
		]);
	});

	it("reports a transaction dropped when a reorg removes it for good", async () => {
		const node = new ScriptedNode();
		node.onPoll = (poll) => {
			if (poll === 1) {
				node.head = 10;
				node.mempool.add(tx);
			}
			if (poll === 2) node.mine(11, 0xb0b, [tx]);
			if (poll === 3) {
				node.mine(11, 0xc0b);
				node.mine(12, 0xc0c);
			}
		};

		expect(await track(node, 3)).toEqual([
			{ type: "pending", tx, at: 10 },
			{ type: "dropped", tx, at: 12, reason: "unknown" },
		]);
	});

	it("does not report a drop while the node has yet to see the transaction or is failing", async () => {
		const node = new ScriptedNode();
		node.head = 10;
		node.onPoll = (poll) => {
			// Polls 1 and 2: the transaction has not propagated to this node.
			if (poll === 3) node.mempool.add(tx);
			if (poll === 6) {
				node.mine(11, 0xb0b, [tx]);
				node.mine(12, 0xb0c);
				node.mine(13, 0xb0d);
			}
		};
		node.fail = (method) => {
			if (node.polls === 4 && method === "eth_getTransactionByHash") {
				return new Error("socket hang up");
			}
			if (node.polls === 5 && method === "eth_blockNumber") {
				return rpcError(-32005, "rate limited");
			}
			return undefined;
		};

		expect(await track(node, 3)).toEqual([
			{ type: "pending", tx, at: 10 },
			confirmed(tx, 11, 0xb0b, 13),
		]);
	});
});

describe("cancellation", () => {
	const tx = 0xa1;
	const hour = 3_600_000;

	it("delivers nothing more once the consumer aborts partway through a block", async () => {
		const node = new ScriptedNode();
		node.mine(1, 0xb01, [0xa1, 0xa2, 0xa3]);
		const controller = new AbortController();
		const seen = [];
		for await (const event of TransactionStream({
			provider: node.provider,
		}).watchConfirmed({
			fromBlock: 1n,
			pollingInterval: hour,
			retry,
			signal: controller.signal,
		})) {
			seen.push(idOf(event.transaction.hash));
			controller.abort();
		}
		expect(seen).toEqual([0xa1]);
	}, 2_000);

	it("ends a tracker promptly while it waits for the next poll", async () => {
		const node = new ScriptedNode();
		node.mempool.add(tx);
		const controller = new AbortController();
		const stream = TransactionStream({ provider: node.provider }).track(
			word(tx),
			{ pollingInterval: hour, signal: controller.signal },
		);
		expect((await stream.next()).value?.type).toBe("pending");
		const waiting = stream.next();
		setTimeout(() => controller.abort(), 5);
		expect(await waiting).toEqual({ done: true, value: undefined });
	}, 2_000);

	it("ends a watcher quietly while it backs off from a failing node", async () => {
		const node = new ScriptedNode();
		node.fail = () => new Error("ECONNREFUSED");
		const controller = new AbortController();
		const waiting = TransactionStream({ provider: node.provider })
			.watchConfirmed({
				retry: { maxRetries: 5, initialDelay: hour, maxDelay: hour },
				signal: controller.signal,
			})
			.next();
		setTimeout(() => controller.abort(), 5);
		expect(await waiting).toEqual({ done: true, value: undefined });
		expect(node.count("eth_blockNumber")).toBe(1);
	}, 2_000);

	it("does not surface a request error that arrives after the abort", async () => {
		const node = new ScriptedNode();
		const controller = new AbortController();
		node.fail = () => {
			// The consumer leaves while the final allowed attempt is in flight.
			controller.abort();
			return new Error("socket hang up");
		};
		const first = TransactionStream({ provider: node.provider })
			.watchConfirmed({
				retry: { ...retry, maxRetries: 0 },
				signal: controller.signal,
			})
			.next();
		expect(await first).toEqual({ done: true, value: undefined });
	}, 2_000);
});
