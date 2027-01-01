/**
 * Devnet Indexer E2E
 *
 * An application follows a local chain over loopback HTTP: InMemoryProvider
 * behind the JSON-RPC server, read by BlockStream and TransactionStream through
 * HttpProvider. The node crashes and reorgs while the application is connected,
 * and the application's own ledger must still match the node.
 */

import { once } from "node:events";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
	BlockStream,
	type BlockStreamConstructorOptions,
	UnrecoverableReorgError,
} from "../block/index.js";
import { createJsonRpcServer } from "../jsonrpc/index.js";
import * as Hex from "../primitives/Hex/index.js";
import {
	HttpProvider,
	InMemoryProvider,
	type Provider,
} from "../provider/index.js";
import { TransactionStream } from "../transaction/index.js";

const ALICE = `0x${"a1".repeat(20)}`;
const BOB = `0x${"b0".repeat(20)}`;
const CAROL = `0x${"ca".repeat(20)}`;

/** Blocks arrive from the node JSON-RPC encoded. */
interface WireBlock {
	number: string;
	hash: string;
	parentHash: string;
	transactions: { hash: string; to: string; value: string }[];
}
type BlockRef = { number: bigint; hash: string };
type IndexerEvent =
	| { type: "blocks"; blocks: WireBlock[] }
	| {
			type: "reorg";
			removed: BlockRef[];
			added: WireBlock[];
			commonAncestor: BlockRef;
	  };
type Ledger = { hash: string; credits: { to: string; value: bigint }[] }[];

async function startNode(chain: InMemoryProvider, port = 0) {
	const node = createJsonRpcServer(
		{ handle: (method, params) => chain.request({ method, params }) },
		{ port },
	);
	await once(node.server, "listening");
	return node;
}

/** Room for a slow machine. A passing wait ends within milliseconds. */
const WAIT = { timeout: 10_000 };

describe("Devnet indexer over HTTP", () => {
	let chain: InMemoryProvider;
	let node: Awaited<ReturnType<typeof startNode>>;
	let client: HttpProvider;
	let clock: number;
	let streams: { return(value: undefined): Promise<unknown> }[];
	let stop: AbortController;

	beforeEach(async () => {
		streams = [];
		stop = new AbortController();
		chain = new InMemoryProvider({
			mining: "manual",
			accounts: [{ address: ALICE, balance: "1000" }],
		});
		node = await startNode(chain);
		client = new HttpProvider({ url: node.url, retry: 1, retryDelay: 1 });
		clock = Number((await blockAt(0n)).timestamp);
	});

	afterEach(async () => {
		vi.restoreAllMocks();
		// return() waits for a pending next(), so end its poll and request first.
		stop.abort();
		await crashNode();
		for (const stream of streams) await stream.return(undefined);
	});

	/** Stop listening and cut live sockets, as a killed process would. */
	async function crashNode() {
		const closed = node.close();
		node.server.closeAllConnections();
		await closed;
	}

	async function rpc<T>(method: string, params: unknown[], via?: Provider) {
		return (await (via ?? client).request({ method, params })) as T;
	}

	const blockAt = (height: bigint) =>
		rpc<{ hash: string; timestamp: string }>("eth_getBlockByNumber", [
			`0x${height.toString(16)}`,
			false,
		]);

	const transfer = (to: string, value: bigint, via?: Provider) =>
		rpc<`0x${string}`>(
			"eth_sendTransaction",
			[{ from: ALICE, to, value: `0x${value.toString(16)}` }],
			via,
		);

	/** Unique timestamps keep competing forks from sharing block hashes. */
	async function mine(count: number, via?: Provider) {
		for (let i = 0; i < count; i++) {
			await rpc("evm_setNextBlockTimestamp", [++clock], via);
			await rpc("evm_mine", [], via);
		}
	}

	const provider = () =>
		client as unknown as BlockStreamConstructorOptions["provider"];
	const options = {
		include: "transactions",
		retry: { maxRetries: 2, initialDelay: 1 },
	} as const;

	function watch(fromBlock = 0n, maxQueuedBlocks = 50) {
		const events = BlockStream({ provider: provider() }).watch({
			...options,
			fromBlock,
			maxQueuedBlocks,
			pollingInterval: 1,
			signal: stop.signal,
		}) as unknown as AsyncGenerator<IndexerEvent, void>;
		streams.push(events);
		return events;
	}

	async function next(events: AsyncGenerator<IndexerEvent, void>) {
		const { value } = await events.next();
		if (!value) throw new Error("Stream ended early");
		return value;
	}

	async function creditsIn(block: WireBlock) {
		const credits = [];
		for (const { hash, to, value } of block.transactions) {
			const receipt = await rpc<{ blockHash: string; status: string }>(
				"eth_getTransactionReceipt",
				[hash],
			);
			expect(receipt.blockHash).toBe(block.hash);
			if (receipt.status === "0x1") credits.push({ to, value: BigInt(value) });
		}
		return credits;
	}

	async function apply(ledger: Ledger, event: IndexerEvent) {
		if (event.type === "reorg") {
			for (const removed of event.removed) {
				expect(ledger.pop()?.hash).toBe(removed.hash);
			}
			expect(ledger.at(-1)?.hash).toBe(event.commonAncestor.hash);
		}
		for (const block of event.type === "reorg" ? event.added : event.blocks) {
			const tip = ledger.at(-1);
			if (tip) expect(block.parentHash).toBe(tip.hash);
			ledger.push({ hash: block.hash, credits: await creditsIn(block) });
		}
	}

	/** Compare the ledger with the node's canonical chain and balances. */
	async function expectSynced(ledger: Ledger, bob: bigint, carol: bigint) {
		const head = BigInt(await rpc<string>("eth_blockNumber", []));
		const canonical: string[] = [];
		for (let height = 0n; height <= head; height++) {
			canonical.push((await blockAt(height)).hash);
		}
		expect(ledger.map((block) => block.hash)).toEqual(canonical);
		const credits = ledger.flatMap((block) => block.credits);
		for (const [address, expected] of [
			[BOB, bob],
			[CAROL, carol],
		] as const) {
			const received = credits
				.filter(({ to }) => to === address)
				.reduce((sum, { value }) => sum + value, 0n);
			expect(received).toBe(expected);
			expect(
				BigInt(await rpc<string>("eth_getBalance", [address, "latest"])),
			).toBe(expected);
		}
	}

	/** Change the chain while the node is down and a stream is polling it. */
	async function duringOutage(change: () => Promise<void>) {
		const { port } = node;
		const request = vi.spyOn(client, "request");
		await crashNode();
		await vi.waitFor(
			() =>
				expect(request.mock.settledResults).toContainEqual({
					type: "rejected",
					value: expect.objectContaining({ code: 4900 }),
				}),
			WAIT,
		);
		request.mockRestore();
		await change();
		node = await startNode(chain, port);
	}

	it("catches up on blocks mined while the node was unreachable", async () => {
		const ledger: Ledger = [];
		const events = watch();
		await apply(ledger, await next(events));
		await transfer(BOB, 10n);
		await transfer(BOB, 5000n); // fails: exceeds ALICE's balance
		await mine(1);
		await apply(ledger, await next(events));
		await expectSynced(ledger, 10n, 0n);

		const resumed = next(events);
		resumed.catch(() => {}); // The outage may fail before this is awaited.
		await duringOutage(async () => {
			await transfer(BOB, 20n, chain);
			await mine(1, chain);
			await transfer(CAROL, 3n, chain);
			await mine(2, chain);
		});
		await apply(ledger, await resumed);
		await apply(ledger, await next(events));
		await apply(ledger, await next(events));
		await expectSynced(ledger, 30n, 3n);
	});

	it("rolls back a reorg that happened while the node was unreachable", async () => {
		const ledger: Ledger = [];
		const events = watch();
		await transfer(BOB, 10n);
		await mine(1);
		const fork = await rpc<string>("evm_snapshot", []);
		const orphan = await transfer(BOB, 20n);
		await mine(2);
		for (let i = 0; i < 4; i++) await apply(ledger, await next(events));
		await expectSynced(ledger, 30n, 0n);

		const resumed = next(events);
		resumed.catch(() => {}); // The outage may fail before this is awaited.
		await duringOutage(async () => {
			await rpc("evm_revert", [fork], chain);
			await transfer(CAROL, 4n, chain);
			await mine(3, chain);
		});
		const event = await resumed;
		if (event.type !== "reorg") throw new Error("Expected a reorg");
		expect(event.commonAncestor.number).toBe(1n);
		expect(event.removed.map((b) => b.number)).toEqual([3n, 2n]);
		expect(event.added.map((b) => b.number)).toEqual(["0x2", "0x3", "0x4"]);
		await apply(ledger, event);
		await expectSynced(ledger, 10n, 4n);
		expect(await rpc("eth_getTransactionReceipt", [orphan])).toBeNull();

		await mine(1);
		await apply(ledger, await next(events));
		await expectSynced(ledger, 10n, 4n);
	});

	it("rejects a reorg deeper than its history, then resyncs from backfill", async () => {
		const events = watch(0n, 2);
		await next(events);
		const fork = await rpc<string>("evm_snapshot", []);
		await transfer(BOB, 50n);
		await mine(4);
		for (let i = 0; i < 4; i++) await next(events);
		await rpc("evm_revert", [fork]);
		await transfer(CAROL, 6n);
		await mine(5);
		await expect(events.next()).rejects.toBeInstanceOf(UnrecoverableReorgError);

		const ledger: Ledger = [];
		const history = BlockStream({ provider: provider() }).backfill({
			...options,
			fromBlock: 0n,
			toBlock: 4n,
			chunkSize: 2,
		}) as unknown as AsyncGenerator<IndexerEvent, void>;
		for await (const event of history) await apply(ledger, event);
		const live = watch(5n);
		await apply(ledger, await next(live));
		await transfer(BOB, 1n);
		await mine(1);
		await apply(ledger, await next(live));
		await expectSynced(ledger, 1n, 6n);
	});

	it("confirms a transaction in the block that re-included it", async () => {
		const hash = await transfer(BOB, 25n);
		const unmined = await rpc<string>("evm_snapshot", []);
		await mine(1);
		const orphaned = await blockAt(1n);
		const updates = TransactionStream({ provider: provider() }).track(hash, {
			confirmations: 3,
			pollingInterval: 1,
			signal: stop.signal,
		});
		streams.push(updates);
		// Reorg only once the tracker has read the transaction in the old block.
		const request = vi.spyOn(client, "request");
		const confirmed = updates.next();
		await vi.waitFor(
			() =>
				expect(request.mock.settledResults).toContainEqual({
					type: "fulfilled",
					value: expect.objectContaining({ blockHash: orphaned.hash }),
				}),
			WAIT,
		);
		request.mockRestore();
		await duringOutage(async () => {
			await rpc("evm_revert", [unmined], chain);
			await mine(1, chain);
		});
		const canonical = await blockAt(1n);
		expect(canonical.hash).not.toBe(orphaned.hash);
		await mine(2);

		const { value: event } = await confirmed;
		if (event?.type !== "confirmed") throw new Error("Expected confirmation");
		expect(event.metadata.chainHead).toBe(3n);
		expect(Hex.fromBytes(event.transaction.receipt.blockHash)).toBe(
			canonical.hash,
		);
		expect((await updates.next()).done).toBe(true);
		expect(await rpc("eth_getBalance", [BOB, "latest"])).toBe("0x19");
	});
});
