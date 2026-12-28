/**
 * Runtime tests for BlockStream module
 *
 * Tests BlockStream backfill, watch, and reorg detection behavior.
 */

import { describe, expect, it, vi } from "vitest";
import type { TypedProvider } from "../provider/TypedProvider.js";
import { BlockStream } from "./BlockStream.js";
import { BlockStreamAbortedError } from "./errors.js";
import { createFetchBlockReceipts } from "./fetchBlockReceipts.js";

// ============================================================================
// Test Fixtures
// ============================================================================

function createMockBlock(
	number: number,
	parentHash?: string,
	hash?: string,
	includeTransactions = false,
) {
	const blockHash =
		hash ?? `0x${"a".repeat(62)}${number.toString(16).padStart(2, "0")}`;
	const parent =
		parentHash ??
		`0x${"a".repeat(62)}${(number - 1).toString(16).padStart(2, "0")}`;

	return {
		hash: blockHash,
		header: {
			number: BigInt(number),
			parentHash: parent,
			timestamp: BigInt(1700000000 + number * 12),
			beneficiary: `0x${"b".repeat(40)}`,
			stateRoot: `0x${"c".repeat(64)}`,
			transactionsRoot: `0x${"d".repeat(64)}`,
			receiptsRoot: `0x${"e".repeat(64)}`,
			logsBloom: new Uint8Array(256),
			difficulty: 0n,
			gasLimit: 30000000n,
			gasUsed: 1000000n,
			extraData: new Uint8Array(0),
			mixHash: `0x${"f".repeat(64)}`,
			nonce: new Uint8Array(8),
			ommersHash: `0x${"0".repeat(64)}`,
		},
		body: {
			transactions: includeTransactions
				? [{ hash: `0x${"1".repeat(64)}` }]
				: [`0x${"1".repeat(64)}`],
			ommers: [],
		},
		size: 1000n,
	};
}

function createMockProvider(
	handlers: Record<string, (params: unknown[]) => unknown>,
): TypedProvider {
	return {
		request: vi.fn(async ({ method, params }) => {
			if (handlers[method]) {
				return handlers[method](params as unknown[]);
			}
			throw new Error(`Unhandled method: ${method}`);
		}),
		on: vi.fn().mockReturnThis(),
		removeListener: vi.fn().mockReturnThis(),
	} as unknown as TypedProvider;
}

// ============================================================================
// BlockStream Constructor Tests
// ============================================================================

describe("BlockStream constructor", () => {
	it("creates BlockStream with provider", () => {
		const provider = createMockProvider({});
		const stream = BlockStream({ provider });

		expect(stream).toBeDefined();
		expect(stream.backfill).toBeDefined();
		expect(stream.watch).toBeDefined();
	});
});

// ============================================================================
// Backfill Tests
// ============================================================================

describe("BlockStream.backfill", () => {
	for (const option of ["chunkSize", "minChunkSize"]) {
		it.each([0, -1, 1.5, Infinity, NaN])(
			`rejects invalid ${option} %s before requesting a block`,
			async (size) => {
				const provider = createMockProvider({});
				const results = BlockStream({ provider }).backfill({
					fromBlock: 1n,
					toBlock: 1n,
					[option]: size,
				});
				await expect(results.next()).rejects.toThrow(RangeError);
				expect(provider.request).not.toHaveBeenCalled();
			},
		);
	}

	it("accepts a one-block chunk and completes the range", async () => {
		const provider = createMockProvider({
			eth_blockNumber: () => "0x1",
			eth_getBlockByNumber: () => createMockBlock(1),
		});
		const results = BlockStream({ provider }).backfill({
			fromBlock: 1n,
			toBlock: 1n,
			chunkSize: 1,
			minChunkSize: 1,
		});
		expect((await results.next()).value?.blocks).toHaveLength(1);
		expect((await results.next()).done).toBe(true);
	});

	it("yields blocks in order", async () => {
		const provider = createMockProvider({
			eth_blockNumber: () => "0x70", // 112
			eth_getBlockByNumber: (params) => {
				const blockNum = Number.parseInt((params as [string])[0], 16);
				return createMockBlock(blockNum);
			},
		});

		const stream = BlockStream({ provider });

		const results: unknown[] = [];
		for await (const result of stream.backfill({
			fromBlock: 100n,
			toBlock: 102n,
		})) {
			results.push(result);
		}

		expect(results.length).toBeGreaterThan(0);
		const firstEvent = results[0] as { type: string; blocks: unknown[] };
		expect(firstEvent.type).toBe("blocks");
		expect(firstEvent.blocks.length).toBeGreaterThan(0);
	});

	it("includes metadata with chainHead", async () => {
		const provider = createMockProvider({
			eth_blockNumber: () => "0x1000", // 4096
			eth_getBlockByNumber: (params) => {
				const blockNum = Number.parseInt((params as [string])[0], 16);
				return createMockBlock(blockNum);
			},
		});

		const stream = BlockStream({ provider });

		const results: unknown[] = [];
		for await (const result of stream.backfill({
			fromBlock: 100n,
			toBlock: 100n,
		})) {
			results.push(result);
		}

		expect(results.length).toBe(1);
		const { metadata } = results[0] as { metadata: { chainHead: bigint } };
		expect(metadata).toBeDefined();
		expect(metadata.chainHead).toBe(4096n);
	});

	it("handles include: transactions", async () => {
		const provider = createMockProvider({
			eth_blockNumber: () => "0x100",
			eth_getBlockByNumber: (params) => {
				const blockNum = Number.parseInt((params as [string])[0], 16);
				const includeTx = (params as [string, boolean])[1];
				return createMockBlock(blockNum, undefined, undefined, includeTx);
			},
		});

		const stream = BlockStream({ provider });

		const results: unknown[] = [];
		for await (const result of stream.backfill({
			fromBlock: 100n,
			toBlock: 100n,
			include: "transactions",
		})) {
			results.push(result);
		}

		expect(results.length).toBe(1);
	});

	it("handles include: receipts", async () => {
		const provider = createMockProvider({
			eth_blockNumber: () => "0x100",
			eth_getBlockByNumber: (params) => {
				const blockNum = Number.parseInt((params as [string])[0], 16);
				return createMockBlock(blockNum, undefined, undefined, true);
			},
			eth_getBlockReceipts: () => [
				{
					transactionHash: `0x${"1".repeat(64)}`,
					blockNumber: "0x64",
					gasUsed: "0x5208",
				},
			],
		});

		const stream = BlockStream({ provider });

		const results: unknown[] = [];
		for await (const result of stream.backfill({
			fromBlock: 100n,
			toBlock: 100n,
			include: "receipts",
		})) {
			results.push(result);
		}

		expect(results.length).toBe(1);
		const event = results[0] as { blocks: Array<{ receipts?: unknown[] }> };
		expect(event.blocks[0].receipts).toBeDefined();
	});

	it("respects AbortSignal", async () => {
		const controller = new AbortController();

		const provider = createMockProvider({
			eth_blockNumber: () => "0x1000",
			eth_getBlockByNumber: () => {
				controller.abort();
				return createMockBlock(100);
			},
		});

		const stream = BlockStream({ provider });

		await expect(async () => {
			for await (const _result of stream.backfill({
				fromBlock: 0n,
				toBlock: 10000n,
				signal: controller.signal,
			})) {
				// consume
			}
		}).rejects.toThrow(BlockStreamAbortedError);
	});
});

// ============================================================================
// Watch Tests
// ============================================================================

describe("BlockStream.watch", () => {
	it("polls and yields new blocks", async () => {
		let blockNumber = 100;

		const provider = createMockProvider({
			eth_blockNumber: () => `0x${(blockNumber++).toString(16)}`,
			eth_getBlockByNumber: (params) => {
				const num = Number.parseInt((params as [string])[0], 16);
				return createMockBlock(num);
			},
		});

		const stream = BlockStream({ provider });
		const controller = new AbortController();
		const results: unknown[] = [];

		setTimeout(() => controller.abort(), 100);

		try {
			for await (const result of stream.watch({
				signal: controller.signal,
				pollingInterval: 10,
			})) {
				results.push(result);
				if (results.length >= 3) {
					controller.abort();
				}
			}
		} catch (e) {
			if (!(e instanceof BlockStreamAbortedError)) throw e;
		}

		expect(results.length).toBeGreaterThanOrEqual(3);
		const firstEvent = results[0] as { type: string };
		expect(firstEvent.type).toBe("blocks");
	});

	it("starts from specified fromBlock", async () => {
		let capturedBlockNum: number | undefined;

		const provider = createMockProvider({
			eth_blockNumber: () => "0x100", // 256
			eth_getBlockByNumber: (params) => {
				const num = Number.parseInt((params as [string])[0], 16);
				capturedBlockNum = num;
				return createMockBlock(num);
			},
		});

		const stream = BlockStream({ provider });
		const controller = new AbortController();

		setTimeout(() => controller.abort(), 50);

		try {
			for await (const _result of stream.watch({
				fromBlock: 200n,
				signal: controller.signal,
				pollingInterval: 10,
			})) {
				expect(_result.metadata.chainHead).toBe(256n);
				controller.abort();
			}
		} catch (e) {
			if (!(e instanceof BlockStreamAbortedError)) throw e;
		}

		expect(capturedBlockNum).toBe(200);
	});

	it("detects reorg via block number regression", async () => {
		let callCount = 0;
		const h100 = `0x${"1".repeat(64)}`;
		const h101 = `0x${"2".repeat(64)}`;
		const h102 = `0x${"3".repeat(64)}`;
		const h101Reorg = `0x${"4".repeat(64)}`;
		// Chain: 100 -> 101 -> 102, then regresses to 101' (parent = 100)
		const blocks: Record<string, ReturnType<typeof createMockBlock>> = {
			"100": createMockBlock(100, undefined, h100),
			"101": createMockBlock(101, h100, h101),
			"102": createMockBlock(102, h101, h102),
			"101_reorg": createMockBlock(101, h100, h101Reorg),
		};

		const provider = createMockProvider({
			eth_blockNumber: () => {
				callCount++;
				if (callCount === 1) return "0x64"; // 100 (initial)
				if (callCount === 2) return "0x65"; // 101
				if (callCount === 3) return "0x66"; // 102
				return "0x65"; // Regress to 101'
			},
			eth_getBlockByNumber: (params) => {
				const num = Number.parseInt((params as [string])[0], 16);
				if (num === 100) return blocks["100"];
				if (num === 101)
					return callCount <= 3 ? blocks["101"] : blocks["101_reorg"];
				if (num === 102) return blocks["102"];
				return null;
			},
		});

		const stream = BlockStream({ provider });
		const controller = new AbortController();
		const results: Array<{
			type: string;
			removed?: Array<{ number: bigint; hash: string }>;
			added?: Array<{ hash: string }>;
			commonAncestor?: { number: bigint; hash: string };
		}> = [];

		setTimeout(() => controller.abort(), 300);

		try {
			for await (const result of stream.watch({
				signal: controller.signal,
				pollingInterval: 5,
			})) {
				results.push(result as (typeof results)[0]);
				if (result.type === "reorg") {
					controller.abort();
				}
			}
		} catch (e) {
			if (!(e instanceof BlockStreamAbortedError)) throw e;
		}

		const reorg = results.find((r) => r.type === "reorg");
		expect(reorg).toBeDefined();
		expect(reorg?.commonAncestor?.number).toBe(100n);
		expect(reorg?.removed?.map((b) => b.hash)).toEqual([h102, h101]);
		expect(reorg?.added?.map((b) => b.hash)).toEqual([h101Reorg]);
	});

	it("detects reorg via parent hash mismatch", async () => {
		let callCount = 0;
		// Block 100, 101, then 102 with wrong parent hash
		const block100 = createMockBlock(100, undefined, `0x${"a".repeat(64)}`);
		const block101 = createMockBlock(
			101,
			`0x${"a".repeat(64)}`,
			`0x${"b".repeat(64)}`,
		);
		// Block 102 points to different parent (not block101)
		const block102_bad = createMockBlock(
			102,
			`0x${"c".repeat(64)}`,
			`0x${"d".repeat(64)}`,
		);
		// The "correct" block 101 on the new chain
		const block101_new = createMockBlock(
			101,
			`0x${"a".repeat(64)}`,
			`0x${"c".repeat(64)}`,
		);

		const provider = createMockProvider({
			eth_blockNumber: () => {
				callCount++;
				if (callCount <= 2) return "0x64"; // 100
				if (callCount <= 4) return "0x65"; // 101
				return "0x66"; // 102
			},
			eth_getBlockByNumber: (params) => {
				const num = Number.parseInt((params as [string])[0], 16);
				if (num === 100) return block100;
				if (num === 101 && callCount <= 4) return block101;
				if (num === 101) return block101_new;
				if (num === 102) return block102_bad;
				return createMockBlock(num);
			},
			eth_getBlockByHash: (params) => {
				const hash = (params as [string])[0];
				if (hash === `0x${"c".repeat(64)}`) return block101_new;
				if (hash === `0x${"a".repeat(64)}`) return block100;
				return null;
			},
		});

		const stream = BlockStream({ provider });
		const controller = new AbortController();
		const results: Array<{ type: string }> = [];

		setTimeout(() => controller.abort(), 300);

		try {
			for await (const result of stream.watch({
				signal: controller.signal,
				pollingInterval: 10,
			})) {
				results.push(result as { type: string });
				if (results.length >= 4) {
					controller.abort();
				}
			}
		} catch (e) {
			if (!(e instanceof BlockStreamAbortedError)) throw e;
		}

		expect(results.length).toBeGreaterThanOrEqual(1);
	});

	it("handles missing blocks by fetching intermediate", async () => {
		let callCount = 0;
		const fetchedBlocks: number[] = [];

		const provider = createMockProvider({
			eth_blockNumber: () => {
				callCount++;
				if (callCount === 1) return "0x64"; // 100
				return "0x67"; // Jump to 103
			},
			eth_getBlockByNumber: (params) => {
				const num = Number.parseInt((params as [string])[0], 16);
				fetchedBlocks.push(num);
				return createMockBlock(num);
			},
		});

		const stream = BlockStream({ provider });
		const controller = new AbortController();
		const results: unknown[] = [];

		setTimeout(() => controller.abort(), 200);

		try {
			for await (const result of stream.watch({
				signal: controller.signal,
				pollingInterval: 10,
			})) {
				results.push(result);
				if (results.length >= 4) {
					controller.abort();
				}
			}
		} catch (e) {
			if (!(e instanceof BlockStreamAbortedError)) throw e;
		}

		// Should have fetched intermediate blocks
		expect(fetchedBlocks).toContain(100);
	});

	it("deduplicates blocks by hash", async () => {
		let _callCount = 0;
		const sameBlock = createMockBlock(100);

		const provider = createMockProvider({
			eth_blockNumber: () => {
				_callCount++;
				return "0x64"; // Always return 100
			},
			eth_getBlockByNumber: () => sameBlock,
		});

		const stream = BlockStream({ provider });
		const controller = new AbortController();
		const results: unknown[] = [];

		setTimeout(() => controller.abort(), 100);

		try {
			for await (const result of stream.watch({
				signal: controller.signal,
				pollingInterval: 10,
			})) {
				results.push(result);
			}
		} catch (e) {
			if (!(e instanceof BlockStreamAbortedError)) throw e;
		}

		// Should only get one blocks event for the initial block
		const blocksEvents = results.filter(
			(r) => (r as { type: string }).type === "blocks",
		);
		expect(blocksEvents.length).toBe(1);
	});

	it("respects AbortSignal", async () => {
		const controller = new AbortController();
		controller.abort();

		const provider = createMockProvider({
			eth_blockNumber: () => "0x100",
		});

		const stream = BlockStream({ provider });

		await expect(async () => {
			for await (const _result of stream.watch({
				signal: controller.signal,
			})) {
				// Should not reach here
			}
		}).rejects.toThrow(BlockStreamAbortedError);
	});
});

// ============================================================================
// Reorg Event Tests
// ============================================================================

describe("Reorg events", () => {
	it("reorg event has removed and added blocks", async () => {
		let callCount = 0;
		const block100 = createMockBlock(100, undefined, `0x${"1".repeat(64)}`);
		const block101 = createMockBlock(
			101,
			`0x${"1".repeat(64)}`,
			`0x${"2".repeat(64)}`,
		);
		// Reorg block at 101 with different hash but same parent
		const block101_reorg = createMockBlock(
			101,
			`0x${"1".repeat(64)}`,
			`0x${"3".repeat(64)}`,
		);

		const provider = createMockProvider({
			eth_blockNumber: () => {
				callCount++;
				if (callCount <= 2) return "0x64"; // 100
				if (callCount <= 4) return "0x65"; // 101
				return "0x65"; // Still 101 but reorg
			},
			eth_getBlockByNumber: (params) => {
				const num = Number.parseInt((params as [string])[0], 16);
				if (num === 100) return block100;
				if (callCount <= 4) return block101;
				return block101_reorg;
			},
			eth_getBlockByHash: (params) => {
				const hash = (params as [string])[0];
				if (hash === `0x${"1".repeat(64)}`) return block100;
				return null;
			},
		});

		const stream = BlockStream({ provider });
		const controller = new AbortController();
		const results: Array<{
			type: string;
			removed?: unknown[];
			added?: unknown[];
		}> = [];

		setTimeout(() => controller.abort(), 300);

		try {
			for await (const result of stream.watch({
				signal: controller.signal,
				pollingInterval: 10,
			})) {
				results.push(result as (typeof results)[0]);
				if (results.some((r) => r.type === "reorg")) {
					controller.abort();
				}
			}
		} catch (e) {
			if (!(e instanceof BlockStreamAbortedError)) throw e;
		}

		const reorg = results.find((r) => r.type === "reorg");
		expect(reorg).toBeDefined();
		expect(reorg?.removed).toHaveLength(1);
		expect(reorg?.added).toHaveLength(1);
	});

	it("handles depth-2 reorg and reports exact commonAncestor", async () => {
		let step = 0;
		const h100 = `0x${"a".repeat(64)}`;
		const h101 = `0x${"b".repeat(64)}`;
		const h102 = `0x${"c".repeat(64)}`;
		const h101b = `0x${"d".repeat(64)}`;
		const h102b = `0x${"e".repeat(64)}`;
		const h103b = `0x${"f".repeat(64)}`;
		const b100 = createMockBlock(100, undefined, h100);
		const b101 = createMockBlock(101, h100, h101);
		const b102 = createMockBlock(102, h101, h102);
		const b101b = createMockBlock(101, h100, h101b);
		const b102b = createMockBlock(102, h101b, h102b);
		const b103b = createMockBlock(103, h102b, h103b);

		const byHash: Record<string, ReturnType<typeof createMockBlock>> = {
			[h100]: b100,
			[h101b]: b101b,
			[h102b]: b102b,
		};

		const provider = createMockProvider({
			eth_blockNumber: () => {
				step++;
				if (step === 1) return "0x64"; // 100
				if (step === 2) return "0x65"; // 101
				if (step === 3) return "0x66"; // 102
				return "0x67"; // 103' on forked branch
			},
			eth_getBlockByNumber: (params) => {
				const num = Number.parseInt((params as [string])[0], 16);
				if (num === 100) return b100;
				if (num === 101) return b101;
				if (num === 102) return b102;
				if (num === 103) return b103b;
				return null;
			},
			eth_getBlockByHash: (params) => byHash[(params as [string])[0]] ?? null,
		});

		const stream = BlockStream({ provider });
		const controller = new AbortController();
		const events: Array<{
			type: string;
			commonAncestor?: { number: bigint; hash: string };
			removed?: Array<{ hash: string }>;
			added?: Array<{ hash: string }>;
		}> = [];

		setTimeout(() => controller.abort(), 300);

		try {
			for await (const ev of stream.watch({
				signal: controller.signal,
				pollingInterval: 5,
			})) {
				events.push(ev as (typeof events)[0]);
				if (ev.type === "reorg") controller.abort();
			}
		} catch (e) {
			if (!(e instanceof BlockStreamAbortedError)) throw e;
		}

		const reorg = events.find((e) => e.type === "reorg");
		expect(reorg).toBeDefined();
		expect(reorg?.commonAncestor?.number).toBe(100n);
		expect(reorg?.commonAncestor?.hash).toBe(h100);
		expect(reorg?.removed?.map((b) => b.hash)).toEqual([h102, h101]);
		expect(reorg?.added?.map((b) => b.hash)).toEqual([h101b, h102b, h103b]);
	});
});

// ============================================================================
// Error Handling Tests
// ============================================================================

describe("Error handling", () => {
	it("retries on network errors", async () => {
		let callCount = 0;

		const provider = createMockProvider({
			eth_blockNumber: () => "0x100",
			eth_getBlockByNumber: () => {
				callCount++;
				if (callCount === 1) {
					throw new Error("network error");
				}
				return createMockBlock(100);
			},
		});

		const stream = BlockStream({ provider });

		const results: unknown[] = [];
		for await (const result of stream.backfill({
			fromBlock: 100n,
			toBlock: 100n,
			retry: { maxRetries: 3, initialDelay: 10 },
		})) {
			results.push(result);
		}

		expect(callCount).toBe(2);
		expect(results.length).toBe(1);
	});

	it("falls back to individual receipts when eth_getBlockReceipts fails", async () => {
		let blockReceiptsCalled = false;
		let individualReceiptsCalled = false;

		const provider = createMockProvider({
			eth_blockNumber: () => "0x100",
			eth_getBlockByNumber: () =>
				createMockBlock(100, undefined, undefined, true),
			eth_getBlockReceipts: () => {
				blockReceiptsCalled = true;
				throw new Error("method not found");
			},
			eth_getTransactionReceipt: () => {
				individualReceiptsCalled = true;
				return {
					transactionHash: `0x${"1".repeat(64)}`,
					blockNumber: "0x64",
					gasUsed: "0x5208",
				};
			},
		});

		const stream = BlockStream({ provider });

		const results: unknown[] = [];
		for await (const result of stream.backfill({
			fromBlock: 100n,
			toBlock: 100n,
			include: "receipts",
		})) {
			results.push(result);
		}

		expect(blockReceiptsCalled).toBe(true);
		expect(individualReceiptsCalled).toBe(true);
		expect(results.length).toBe(1);
	});
});

// ============================================================================
// Edge Cases
// ============================================================================

describe("Edge cases", () => {
	it("handles empty block ranges", async () => {
		const provider = createMockProvider({
			eth_blockNumber: () => "0x100",
			eth_getBlockByNumber: () => createMockBlock(100),
		});

		const stream = BlockStream({ provider });

		const results: unknown[] = [];
		for await (const result of stream.backfill({
			fromBlock: 100n,
			toBlock: 99n, // Empty range
		})) {
			results.push(result);
		}

		expect(results.length).toBe(0);
	});

	it("handles single block range", async () => {
		const provider = createMockProvider({
			eth_blockNumber: () => "0x100",
			eth_getBlockByNumber: () => createMockBlock(100),
		});

		const stream = BlockStream({ provider });

		const results: unknown[] = [];
		for await (const result of stream.backfill({
			fromBlock: 100n,
			toBlock: 100n,
		})) {
			results.push(result);
		}

		expect(results.length).toBe(1);
		const event = results[0] as { blocks: unknown[] };
		expect(event.blocks.length).toBe(1);
	});
});

describe("Receipt completeness", () => {
	const hash = `0x${"1".repeat(64)}`;
	const range = {
		fromBlock: 100n,
		toBlock: 100n,
		include: "receipts" as const,
		retry: { maxRetries: 2, initialDelay: 1 },
	};
	const receiptsOf = (event: unknown) =>
		(event as { blocks: Array<{ receipts: unknown[] }> }).blocks[0]?.receipts;

	it("reads receipts one by one when eth_getBlockReceipts returns null", async () => {
		const stream = BlockStream({
			provider: createMockProvider({
				eth_blockNumber: () => "0x100",
				eth_getBlockByNumber: () =>
					createMockBlock(100, undefined, undefined, true),
				eth_getBlockReceipts: () => null,
				eth_getTransactionReceipt: () => ({ transactionHash: hash }),
			}),
		});
		const { value } = await stream.backfill(range).next();
		expect(receiptsOf(value)).toEqual([{ transactionHash: hash }]);
	});

	const otherHash = `0x${"ab".repeat(32)}`;
	const first = { transactionHash: hash };
	const second = { transactionHash: otherHash };

	it.each([
		{ batch: [] },
		{ batch: [first] },
		{ batch: [first, null] },
		{ batch: [first, first] },
		{ batch: [second, first] },
		{ batch: [first, second, first] },
	])(
		"falls back when the batch does not match the block: $batch",
		async ({ batch }) => {
			const stream = BlockStream({
				provider: createMockProvider({
					eth_blockNumber: () => "0x100",
					eth_getBlockByNumber: () => ({
						...createMockBlock(100),
						body: { transactions: [{ hash }, { hash: otherHash }] },
					}),
					eth_getBlockReceipts: () => batch,
					eth_getTransactionReceipt: ([transactionHash]) => ({
						transactionHash,
					}),
				}),
			});
			const { value } = await stream.backfill(range).next();
			expect(receiptsOf(value)).toEqual([first, second]);
		},
	);

	it("keeps using batch receipts after a partial response", async () => {
		const batch = [first, { transactionHash: `0x${"AB".repeat(32)}` }];
		const getBatch = vi.fn().mockReturnValueOnce([]).mockReturnValue(batch);
		const provider = createMockProvider({
			eth_getBlockReceipts: getBatch,
			eth_getTransactionReceipt: ([transactionHash]) => ({ transactionHash }),
		});
		const fetch = createFetchBlockReceipts(provider);
		const block = { hash: "0x1", transactions: [hash, otherHash] };
		expect(await fetch(block)).toEqual([first, second]);
		expect(await fetch(block)).toBe(batch);
	});

	it("rejects mismatched individual receipts after an incomplete batch", async () => {
		const provider = createMockProvider({
			eth_getBlockReceipts: () => [first],
			eth_getTransactionReceipt: () => first,
		});
		await expect(
			createFetchBlockReceipts(provider)(
				{ hash: "0x1", transactions: [hash, otherHash] },
				{ maxRetries: 1 },
			),
		).rejects.toThrow(otherHash);
	});

	it("rejects receipts from the block that holds the transaction after a reorg", async () => {
		const moved = { transactionHash: hash, blockHash: "0x2" };
		const fetchFor = (batch: unknown) =>
			createFetchBlockReceipts(
				createMockProvider({
					eth_getBlockReceipts: () => batch,
					eth_getTransactionReceipt: () => moved,
				}),
			)({ hash: "0x1", transactions: [hash] }, { maxRetries: 1 });
		await expect(fetchFor(null)).rejects.toThrow(`${hash} in block 0x1`);
		await expect(fetchFor([moved])).rejects.toThrow(`${hash} in block 0x1`);
	});

	it("retries a missing receipt instead of dropping it", async () => {
		let calls = 0;
		const stream = BlockStream({
			provider: createMockProvider({
				eth_blockNumber: () => "0x100",
				eth_getBlockByNumber: () =>
					createMockBlock(100, undefined, undefined, true),
				eth_getBlockReceipts: () => {
					throw new Error("method not found");
				},
				eth_getTransactionReceipt: () =>
					++calls === 1 ? null : { transactionHash: hash },
			}),
		});
		const { value } = await stream.backfill(range).next();
		expect(receiptsOf(value)).toEqual([{ transactionHash: hash }]);
		expect(calls).toBe(2);
	});

	it("fails instead of yielding a block without all of its receipts", async () => {
		const stream = BlockStream({
			provider: createMockProvider({
				eth_blockNumber: () => "0x100",
				eth_getBlockByNumber: () =>
					createMockBlock(100, undefined, undefined, true),
				eth_getBlockReceipts: () => null,
				eth_getTransactionReceipt: () => null,
			}),
		});
		await expect(stream.backfill(range).next()).rejects.toThrow(
			`Receipt ${hash} not found`,
		);
	});
});

describe("Chunk sizes", () => {
	it.each([{ chunkSize: 0 }, { chunkSize: -1 }, { minChunkSize: 0 }])(
		"rejects %o instead of looping forever",
		async (sizes) => {
			const stream = BlockStream({
				provider: createMockProvider({
					eth_blockNumber: () => "0x100",
					eth_getBlockByNumber: () => createMockBlock(100),
				}),
			});
			await expect(
				stream.backfill({ fromBlock: 100n, toBlock: 100n, ...sizes }).next(),
			).rejects.toThrow(RangeError);
		},
	);
});

describe("Head reads", () => {
	const collectFirst = async (
		provider: TypedProvider,
		options: { fromBlock?: bigint },
	) => {
		for await (const event of BlockStream({ provider }).watch({
			...options,
			pollingInterval: 1,
			retry: { initialDelay: 1 },
		})) {
			return event;
		}
		throw new Error("watch ended without an event");
	};
	const blockByNumber = (params: unknown[]) =>
		createMockBlock(Number(params[0]));

	it("reports the chain head when fromBlock is behind it", async () => {
		const provider = createMockProvider({
			eth_blockNumber: () => "0x64",
			eth_getBlockByNumber: blockByNumber,
		});
		const event = await collectFirst(provider, { fromBlock: 10n });
		expect(event.metadata.chainHead).toBe(100n);
	});

	it("waits for a fromBlock above the chain head", async () => {
		let head = 8;
		const provider = createMockProvider({
			eth_blockNumber: () => `0x${(head++).toString(16)}`,
			eth_getBlockByNumber: (params) =>
				Number(params[0]) < head ? blockByNumber(params) : null,
		});
		const event = await collectFirst(provider, { fromBlock: 14n });
		expect(event).toMatchObject({
			type: "blocks",
			blocks: [{ header: { number: 14n } }],
			metadata: { chainHead: 14n },
		});
	});

	it.each(["watch", "backfill"] as const)(
		"%s retries the first head read",
		async (mode) => {
			let reads = 0;
			const provider = createMockProvider({
				eth_blockNumber: () => {
					if (reads++ === 0) throw new Error("network error");
					return "0x0";
				},
				eth_getBlockByNumber: blockByNumber,
			});
			const retry = { initialDelay: 1 };
			const events =
				mode === "watch"
					? BlockStream({ provider }).watch({ retry })
					: BlockStream({ provider }).backfill({
							fromBlock: 0n,
							toBlock: 0n,
							retry,
						});
			const { value } = await events.next();
			await events.return(undefined);
			expect(value.metadata.chainHead).toBe(0n);
			expect(reads).toBe(2);
		},
	);
});

describe("Abandoned reads", () => {
	const failFirstRead = () => {
		const read: string[] = [];
		const request = async (id: string) => {
			read.push(id);
			await new Promise((resolve) => setTimeout(resolve, 1));
			if (read[0] === id) throw new Error("read failed");
		};
		return { read, request };
	};
	const settle = () => new Promise((resolve) => setTimeout(resolve, 100));

	it("stops the other block reads of a failed range", async () => {
		const { read, request } = failFirstRead();
		const provider = createMockProvider({
			eth_blockNumber: () => "0x64",
			eth_getBlockByNumber: async (params) => {
				await request(params[0] as string);
				return createMockBlock(Number(params[0]));
			},
		});
		const backfill = BlockStream({ provider }).backfill({
			fromBlock: 0n,
			toBlock: 99n,
			retry: { maxRetries: 1 },
		});
		await expect(backfill.next()).rejects.toThrow("read failed");
		await settle();
		expect(read.length).toBeLessThanOrEqual(16);
	});

	it("stops the other receipt reads of a failed block", async () => {
		const { read, request } = failFirstRead();
		const provider = createMockProvider({
			eth_getBlockReceipts: () => {
				throw Object.assign(new Error("method not found"), { code: -32601 });
			},
			eth_getTransactionReceipt: async (params) => {
				await request(params[0] as string);
				return { transactionHash: params[0] };
			},
		});
		const transactions = Array.from({ length: 100 }, (_, i) => `0x${i}`);
		await expect(
			createFetchBlockReceipts(provider)(
				{ hash: "0x1", transactions },
				{ maxRetries: 1 },
			),
		).rejects.toThrow("read failed");
		await settle();
		expect(read.length).toBeLessThanOrEqual(16);
	});
});
