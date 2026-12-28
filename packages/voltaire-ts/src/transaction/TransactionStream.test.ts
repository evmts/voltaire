import { expect, it } from "vitest";
import * as Receipt from "../primitives/Receipt/index.js";
import * as Status from "../primitives/TransactionStatus/index.js";
import type { TypedProvider } from "../provider/TypedProvider.js";
import { TransactionStream } from "./TransactionStream.js";

const from = `0x${"11".repeat(20)}`;
const to = `0x${"22".repeat(20)}`;
const blockHash = `0x${"33".repeat(32)}`;
const blockNumber = "0x1";
const retry = { maxRetries: 1, initialDelay: 0, maxDelay: 0 };

function tx(i: number, input = "0x") {
	return {
		hash: `0x${i.toString(16).padStart(64, "0")}` as const,
		blockHash,
		blockNumber,
		from,
		to,
		input,
		gas: "0x5208",
		nonce: `0x${i}`,
		transactionIndex: `0x${i}`,
		type: "0x2",
	};
}

function receipt(transactionHash: string) {
	const transactionIndex = `0x${transactionHash.slice(-1)}`;
	return {
		transactionHash,
		transactionIndex,
		blockHash,
		blockNumber,
		from,
		to,
		cumulativeGasUsed: "0x5208",
		gasUsed: "0x5208",
		effectiveGasPrice: "0x0",
		contractAddress: null,
		type: "0x2",
		status: "0x1",
		logs: [
			{
				transactionHash,
				transactionIndex,
				blockHash,
				blockNumber,
				address: to,
				topics: [blockHash],
				data: "0xab",
				logIndex: "0x0",
				removed: false,
			},
		],
		logsBloom: `0x${"00".repeat(256)}`,
	};
}

function mock(
	transactions: ReturnType<typeof tx>[],
	getReceipt: (hash: string) => unknown = receipt,
) {
	return {
		async request({ method, params }: { method: string; params?: unknown[] }) {
			switch (method) {
				case "eth_blockNumber":
					return blockNumber;
				case "eth_getBlockByNumber":
					return { number: blockNumber, hash: blockHash, transactions };
				case "eth_pendingTransactions":
					return transactions;
				case "eth_getTransactionByHash":
					return transactions[0];
				case "eth_getTransactionReceipt":
					return getReceipt(String(params?.[0]));
				default:
					throw new Error(method);
			}
		},
	} as unknown as TypedProvider;
}

for (const failure of ["null", "throw", "stale"]) {
	it(`retries a ${failure} receipt before yielding the first event`, async () => {
		let attempts = 0;
		const provider = mock([tx(0), tx(1)], (hash) => {
			if (hash === tx(1).hash && ++attempts === 1) {
				if (failure === "null") return null;
				if (failure === "stale")
					return { ...receipt(hash), blockHash: tx(0).hash };
				throw new Error("transient");
			}
			return receipt(hash);
		});
		const stream = TransactionStream({ provider }).watchConfirmed({
			fromBlock: 1n,
			retry,
		});
		const events = [];
		for await (const event of stream) {
			events.push(event.transaction.transactionIndex);
			if (events.length === 2) break;
		}
		expect(attempts).toBe(2);
		expect(events).toEqual([0, 1]);
	});
}

it("exhausts the receipt retry budget before any partial block is visible", async () => {
	let attempts = 0;
	const provider = mock([tx(0), tx(1)], (hash) => {
		if (hash !== tx(1).hash) return receipt(hash);
		attempts++;
		return null;
	});
	const stream = TransactionStream({ provider }).watchConfirmed({
		fromBlock: 1n,
		retry,
	});
	await expect(stream.next()).rejects.toThrow(/receipt/);
	expect(attempts).toBe(2);
});

for (const variant of ["success", "failed", "historical", "blob"]) {
	it(`preserves ${variant} receipts in poll, track and watchConfirmed`, async () => {
		const raw = {
			...receipt(tx(0).hash),
			...(variant === "failed" && { status: "0x0" }),
			...(variant === "historical" && {
				status: undefined,
				root: blockHash,
				type: "0x0",
			}),
			...(variant === "blob" && {
				type: "0x3",
				blobGasUsed: "0x20000",
				blobGasPrice: "0x1",
			}),
		};
		const provider = mock([tx(0)], () => raw);
		const stream = TransactionStream({ provider });
		const polled = await Receipt.poll(tx(0).hash, { request: async () => raw });
		const tracked = await stream
			.track(tx(0).hash, { timeout: 100, pollingInterval: 1 })
			.next();
		const watched = await stream
			.watchConfirmed({ fromBlock: 1n, retry })
			.next();
		expect(tracked.value.transaction.receipt).toEqual(polled);
		expect(watched.value.transaction.receipt).toEqual(polled);
		expect(polled.logs[0]?.data).toEqual(new Uint8Array([0xab]));
		expect(polled.logs[0]?.topics[0]).toHaveLength(32);
		if (variant === "historical") {
			expect(polled.root).toHaveLength(32);
			expect(polled.status).toBeUndefined();
		} else if (variant === "failed") {
			expect(polled.status).toEqual(Status.failed());
		} else {
			expect(polled.status).toEqual(Status.success(polled.gasUsed));
		}
		if (variant === "blob") {
			expect(polled.blobGasUsed).toBe(131072n);
			expect(polled.blobGasPrice).toBe(1n);
		}
	});
}

for (const mode of ["watchPending", "watchConfirmed"] as const) {
	it(`${mode} ignores short calldata for a method filter`, async () => {
		const provider = mock(
			[
				"0x",
				"0x12",
				"0x1234",
				"0x123456",
				"0x12345670",
				"0x12345678",
				"0x12345678ff",
			].map((input, i) => tx(i, input)),
		);
		const source = TransactionStream({ provider })[mode]({
			filter: { methodId: "0x12345678" },
		});
		const sizes = [];
		for await (const { transaction } of source) {
			sizes.push(transaction.input.length);
			if (sizes.length === 2) break;
		}
		expect(sizes).toEqual([4, 5]);
	});
}

it("track yields pending -> confirmed, handles offline RPC on timeout, and checks receipt blockHash", async () => {
	const { StreamAbortedError } = await import("../stream/errors.js");
	const { TransactionStreamAbortedError } = await import("./errors.js");
	expect(new TransactionStreamAbortedError()).toBeInstanceOf(
		StreamAbortedError,
	);

	// 1. Offline RPC on timeout still yields dropped/timeout without throwing
	const offlineProvider = {
		request: async () => {
			throw new Error("ECONNREFUSED");
		},
		on: () => offlineProvider,
		removeListener: () => offlineProvider,
	};
	const offlineStream = TransactionStream({
		provider: offlineProvider as never,
	});
	const timeoutRes = await offlineStream
		.track(tx(0).hash, { timeout: 10, pollingInterval: 5 })
		.next();
	expect(timeoutRes.value?.type).toBe("dropped");
	if (timeoutRes.value?.type === "dropped") {
		expect(timeoutRes.value.reason).toBe("timeout");
		expect(timeoutRes.value.metadata.chainHead).toBe(0n);
	}

	// 2. Pending -> mined with mismatched receipt blockHash (mid-flight reorg) -> matching receipt -> confirmed
	let pollStep = 0;
	const wrongBlockHash = `0x${"99".repeat(32)}`;
	const reorgProvider = {
		request: async ({ method }: { method: string }) => {
			if (method === "eth_blockNumber") return "0x5";
			if (method === "eth_getTransactionByHash") {
				pollStep++;
				if (pollStep === 1) {
					return { ...tx(0), blockNumber: null, blockHash: null };
				}
				return { ...tx(0), blockNumber: "0x5", blockHash };
			}
			if (method === "eth_getTransactionReceipt") {
				if (pollStep === 2) {
					return { ...receipt(tx(0).hash), blockHash: wrongBlockHash };
				}
				return receipt(tx(0).hash);
			}
			return null;
		},
		on: () => reorgProvider,
		removeListener: () => reorgProvider,
	};
	const events = [];
	for await (const ev of TransactionStream({
		provider: reorgProvider as never,
	}).track(tx(0).hash, {
		pollingInterval: 5,
		timeout: 500,
		confirmations: 1,
	})) {
		events.push(ev);
	}
	expect(events.map((e) => e.type)).toEqual(["pending", "confirmed"]);
	expect(pollStep).toBe(3);
});

it("track ignores unrelated transactions and receipts from the same block", async () => {
	const expected = tx(10);
	const uppercase = { ...expected, hash: expected.hash.replace("a", "A") };
	let reads = 0;
	let receipts = 0;
	const provider = {
		async request({ method }: { method: string }) {
			if (method === "eth_blockNumber") return blockNumber;
			if (method === "eth_getTransactionByHash") {
				return ++reads === 1 ? tx(1) : uppercase;
			}
			if (method === "eth_getTransactionReceipt") {
				return receipt(++receipts === 1 ? tx(1).hash : uppercase.hash);
			}
			throw new Error(method);
		},
	} as unknown as TypedProvider;
	const tracked = TransactionStream({ provider }).track(expected.hash, {
		pollingInterval: 1,
		timeout: 500,
	});
	const result = await tracked.next();
	expect(result.value?.type).toBe("confirmed");
	expect(result.value?.transaction.transactionIndex).toBe(10);
	expect(reads).toBe(3);
	expect(receipts).toBe(2);
});

it("track stops after cancellation during a receipt read", async () => {
	const controller = new AbortController();
	const provider = mock([tx(0)], (hash) => {
		controller.abort();
		return receipt(hash);
	});
	const tracked = TransactionStream({ provider }).track(tx(0).hash, {
		signal: controller.signal,
	});
	expect((await tracked.next()).done).toBe(true);
});

it("stops yielding a pending batch after cancellation", async () => {
	const controller = new AbortController();
	const provider = mock([tx(0), tx(1)]);
	const pending = TransactionStream({ provider }).watchPending({
		signal: controller.signal,
	});
	expect((await pending.next()).value?.type).toBe("pending");
	controller.abort();
	expect((await pending.next()).done).toBe(true);
});

for (const method of ["eth_blockNumber", "eth_pendingTransactions"]) {
	it(`honors the retry budget for ${method}`, async () => {
		for (const maxRetries of [0, 1]) {
			let attempts = 0;
			const provider = {
				async request(req: { method: string }) {
					if (req.method === method && attempts++ === 0)
						throw new Error("offline");
					return req.method === "eth_blockNumber" ? blockNumber : [tx(0)];
				},
			} as unknown as TypedProvider;
			const pending = TransactionStream({ provider }).watchPending({
				pollingInterval: 1,
				retry: { ...retry, maxRetries },
			});
			if (maxRetries === 0) {
				await expect(pending.next()).rejects.toThrow("offline");
			} else {
				expect((await pending.next()).value?.type).toBe("pending");
			}
			expect(attempts).toBe(maxRetries + 1);
		}
	});
}
