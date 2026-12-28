/**
 * ForkProvider block selection, with an in-process FFI double.
 * The block payload matches the JSON written by blockchain/c_api.zig.
 */

import { describe, expect, it } from "vitest";
import type { HexType } from "../primitives/Hex/HexType.js";
import * as Hex from "../primitives/Hex/index.js";
import { ForkProvider } from "./ForkProvider.js";
import type { ForkProviderOptions } from "./ForkProviderOptions.js";
import type { Provider } from "./Provider.js";
import type { RequestArguments } from "./types.js";

const FORK_BLOCK = 1000n;
const ADDRESS = `0x${"12".repeat(20)}`;
const ZERO_HASH = `0x${"00".repeat(32)}`;
const NOT_FOUND = -3;

function ffiBlock(out: Uint8Array): number {
	const json = JSON.stringify({
		hash: ZERO_HASH,
		parentHash: ZERO_HASH,
		number: FORK_BLOCK.toString(),
		difficulty: "0",
		gasLimit: "1",
		gasUsed: "0",
		timestamp: "1",
		nonce: "0",
		size: "1",
		transactions: "0x",
		ommers: "0x",
		withdrawals: "0x",
	});
	out.set(new TextEncoder().encode(`${json}\0`));
	return 0;
}

const encode = (value: string) => new TextEncoder().encode(`${value}\0`);
const decode = (value: unknown) =>
	new TextDecoder().decode(value as Uint8Array).replace("\0", "");

/** State manager double that keeps writes in a map, with fork defaults. */
function createStateManagerFfi() {
	let state = new Map<string, string>();
	const snapshots: Map<string, string>[] = [];
	const write = (key: string, value: string) => {
		state.set(key, value);
		return 0;
	};
	const read = (out: Uint8Array, value: string) => {
		out.set(encode(value));
		return 0;
	};
	const code = (address: unknown) =>
		Hex.toBytes((state.get(`code:${decode(address)}`) ?? "0x") as HexType);
	return {
		fork_backend_create: () => 1n,
		state_manager_create_with_fork: () => 1n,
		state_manager_get_balance_sync: (
			_handle: bigint,
			address: unknown,
			out: Uint8Array,
		) => read(out, state.get(`balance:${decode(address)}`) ?? "0xf0"),
		state_manager_set_balance: (
			_handle: bigint,
			address: unknown,
			value: unknown,
		) => write(`balance:${decode(address)}`, decode(value)),
		state_manager_get_nonce_sync: (
			_handle: bigint,
			address: unknown,
			out: BigUint64Array,
		) => {
			out[0] = BigInt(state.get(`nonce:${decode(address)}`) ?? "0");
			return 0;
		},
		state_manager_set_nonce: (
			_handle: bigint,
			address: unknown,
			nonce: bigint,
		) => write(`nonce:${decode(address)}`, nonce.toString()),
		state_manager_get_storage_sync: (
			_handle: bigint,
			address: unknown,
			slot: unknown,
			out: Uint8Array,
		) =>
			read(out, state.get(`slot:${decode(address)}:${decode(slot)}`) ?? "0x0"),
		state_manager_set_storage: (
			_handle: bigint,
			address: unknown,
			slot: unknown,
			value: unknown,
		) => write(`slot:${decode(address)}:${decode(slot)}`, decode(value)),
		state_manager_get_code_len_sync: (
			_handle: bigint,
			address: unknown,
			out: BigUint64Array,
		) => {
			out[0] = BigInt(code(address).length);
			return 0;
		},
		state_manager_get_code_sync: (
			_handle: bigint,
			address: unknown,
			out: Uint8Array,
		) => {
			out.set(code(address));
			return 0;
		},
		state_manager_set_code: (
			_handle: bigint,
			address: unknown,
			bytes: Uint8Array,
		) => write(`code:${decode(address)}`, Hex.fromBytes(bytes)),
		state_manager_snapshot: (_handle: bigint, out: BigUint64Array) => {
			out[0] = BigInt(snapshots.push(new Map(state)) - 1);
			return 0;
		},
		state_manager_revert_to_snapshot: (_handle: bigint, id: bigint) => {
			state = new Map(snapshots[Number(id)]);
			return 0;
		},
	};
}

const blockchainFfi = {
	fork_block_cache_create: () => 1n,
	blockchain_create_with_fork: () => 1n,
	blockchain_has_block: () => false,
	blockchain_get_block_by_number: (
		_handle: bigint,
		number: bigint,
		out: Uint8Array,
	) => (number === FORK_BLOCK ? ffiBlock(out) : NOT_FOUND),
	blockchain_get_block_by_hash: () => NOT_FOUND,
};

function setup(respond: (args: RequestArguments) => unknown = () => "0xup") {
	const calls: RequestArguments[] = [];
	const rpcClient = {
		request: async (args: RequestArguments) => {
			calls.push(args);
			return respond(args);
		},
	} as unknown as Provider;
	const provider = new ForkProvider({
		fork: { forkUrl: "http://unused.invalid", forkBlockNumber: FORK_BLOCK },
		rpcClient,
		ffi: {
			stateManager: createStateManagerFfi(),
			blockchain: blockchainFfi,
		} as unknown as ForkProviderOptions["ffi"],
	});
	return { provider, calls };
}

describe("ForkProvider block selection", () => {
	it.each([
		["eth_call", [{ to: ADDRESS }, "latest"], [{ to: ADDRESS }, "0x3e8"]],
		["eth_call", [{ to: ADDRESS }], [{ to: ADDRESS }, "0x3e8"]],
		["eth_estimateGas", [{ to: ADDRESS }], [{ to: ADDRESS }, "0x3e8"]],
		["eth_getProof", [ADDRESS, [], "safe"], [ADDRESS, [], "0x3e8"]],
		["eth_feeHistory", ["0x4", "latest", [50]], ["0x4", "0x3e8", [50]]],
		["eth_getBlockReceipts", ["finalized"], ["0x3e8"]],
		[
			"eth_getLogs",
			[{ address: ADDRESS, fromBlock: "0x1" }],
			[{ address: ADDRESS, fromBlock: "0x1", toBlock: "0x3e8" }],
		],
		[
			"eth_newFilter",
			[{ fromBlock: "0x1" }],
			[{ fromBlock: "0x1", toBlock: "0x3e8" }],
		],
		[
			"eth_call",
			[{ to: ADDRESS }, { blockNumber: "latest" }],
			[{ to: ADDRESS }, "0x3e8"],
		],
		["debug_traceBlockByNumber", ["latest"], ["0x3e8"]],
		["debug_getRawBlock", ["latest"], ["0x3e8"]],
		["debug_getRawHeader", ["pending"], ["0x3e8"]],
		["debug_getRawReceipts", ["latest"], ["0x3e8"]],
		["eth_getHeaderByNumber", ["latest"], ["0x3e8"]],
		[
			"eth_getRawTransactionByBlockNumberAndIndex",
			["latest", "0x0"],
			["0x3e8", "0x0"],
		],
		[
			"eth_getLogs",
			[{ blockHash: null, fromBlock: "0x1" }],
			[{ fromBlock: "0x1", toBlock: "0x3e8" }],
		],
		["eth_getLogs", [], [{ fromBlock: "0x3e8", toBlock: "0x3e8" }]],
	])("pins %s %j to the fork block", async (method, params, expected) => {
		const { provider, calls } = setup();
		await provider.request({ method, params });
		expect(calls).toEqual([{ method, params: expected }]);
	});

	it.each([
		["eth_call", [{ to: ADDRESS }, "0x64"]],
		["eth_getLogs", [{ blockHash: ZERO_HASH }]],
		["eth_getTransactionByHash", [ZERO_HASH]],
		["eth_gasPrice", []],
		["eth_getFilterChanges", ["0x1"]],
	])("forwards %s %j unchanged", async (method, params) => {
		const { provider, calls } = setup();
		await provider.request({ method, params });
		expect(calls).toEqual([{ method, params }]);
	});

	it("reads state before the fork from upstream and fork state locally", async () => {
		const { provider, calls } = setup();
		const balance = (tag: unknown) =>
			provider.request({ method: "eth_getBalance", params: [ADDRESS, tag] });
		expect(await balance("latest")).toBe("0xf0");
		expect(await balance("0x3e8")).toBe("0xf0");
		expect(calls).toEqual([]);
		expect(await balance("0x64")).toBe("0xup");
		expect(await balance("earliest")).toBe("0xup");
		expect(await balance({ blockNumber: "0x64" })).toBe("0xup");
		expect(calls).toHaveLength(3);
	});

	it("returns fork blocks with their transactions", async () => {
		const block = {
			number: "0x3e8",
			transactions: [`0x${"ab".repeat(32)}`],
			withdrawals: [],
			blobGasUsed: "0x20000",
		};
		const { provider, calls } = setup(() => block);
		expect(
			await provider.request({
				method: "eth_getBlockByNumber",
				params: ["latest", false],
			}),
		).toEqual(block);
		expect(calls).toEqual([
			{ method: "eth_getBlockByNumber", params: ["0x3e8", false] },
		]);
	});

	it("hides upstream blocks after the fork point", async () => {
		const { provider } = setup(() => ({ number: "0x3e9", transactions: [] }));
		expect(
			await provider.request({
				method: "eth_getBlockByNumber",
				params: ["0x3e9", false],
			}),
		).toBeNull();
		expect(
			await provider.request({
				method: "eth_getBlockByHash",
				params: [ZERO_HASH, false],
			}),
		).toBeNull();
	});
});

describe("ForkProvider blocks after the fork point", () => {
	it.each([
		["eth_call", [{ to: ADDRESS }, "0x3e9"]],
		["eth_estimateGas", [{ to: ADDRESS }, { blockNumber: "0x3e9" }]],
		["eth_getProof", [ADDRESS, [], "0x3e9"]],
		["eth_feeHistory", ["0x4", "0x3e9", []]],
		["eth_getBalance", [ADDRESS, "0x3e9"]],
		["eth_getStorageAt", [ADDRESS, "0x0", "0x3e9"]],
		["eth_newFilter", [{ fromBlock: "0x3e9" }]],
		["debug_traceBlockByNumber", ["0x3e9"]],
		["debug_getRawBlock", ["0x3e9"]],
	])("rejects %s %j", async (method, params) => {
		const { provider, calls } = setup();
		await expect(provider.request({ method, params })).rejects.toThrow(
			"Block not found",
		);
		expect(calls).toEqual([]);
	});

	it.each([
		["eth_getBlockReceipts", ["0x3e9"]],
		["eth_getHeaderByNumber", ["0x3e9"]],
		["eth_getBlockTransactionCountByNumber", ["0x3e9"]],
		["eth_getTransactionByBlockNumberAndIndex", ["0x3e9", "0x0"]],
	])("answers null for %s %j", async (method, params) => {
		const { provider, calls } = setup();
		expect(await provider.request({ method, params })).toBeNull();
		expect(calls).toEqual([]);
	});

	it("ends eth_getLogs ranges at the fork block", async () => {
		const { provider, calls } = setup(() => []);
		const logs = (filter: Record<string, string>) =>
			provider.request({ method: "eth_getLogs", params: [filter] });
		expect(await logs({ fromBlock: "0x3e9", toBlock: "0x3f0" })).toEqual([]);
		expect(calls).toEqual([]);
		await logs({ fromBlock: "0x1", toBlock: "0x3f0" });
		expect(calls).toEqual([
			{
				method: "eth_getLogs",
				params: [{ fromBlock: "0x1", toBlock: "0x3e8" }],
			},
		]);
	});

	it.each([
		["eth_call", [{ to: ADDRESS }, 1001]],
		["eth_call", [{ to: ADDRESS }, "1001"]],
		["eth_getLogs", [{ fromBlock: "0x1", toBlock: 1001 }]],
	])(
		"rejects the block in %s %j without asking upstream",
		async (method, params) => {
			const { provider, calls } = setup();
			await expect(provider.request({ method, params })).rejects.toThrow(
				"Invalid block: 1001",
			);
			expect(calls).toEqual([]);
		},
	);

	it.each([
		["eth_newBlockFilter", []],
		["eth_newPendingTransactionFilter", []],
		["eth_subscribe", ["newHeads"]],
		["eth_newFilter", [{ blockHash: ZERO_HASH }]],
		["debug_storageRangeAt", [ZERO_HASH, 0, ADDRESS, "0x0", 1]],
		["debug_unlisted", []],
		["trace_block", ["latest"]],
		["txpool_content", []],
		["eth_unlisted", ["latest"]],
		["eth_sendTransaction", [{ to: ADDRESS }]],
		["eth_sendRawTransaction", ["0x"]],
		["eth_sendRawTransactionSync", ["0x"]],
		["personal_sendTransaction", [{ to: ADDRESS }, ""]],
		["wallet_sendCalls", [{}]],
	])(
		"rejects %s %j, which would reach the live chain",
		async (method, params) => {
			const { provider, calls } = setup();
			await expect(provider.request({ method, params })).rejects.toMatchObject({
				code: 4200,
			});
			expect(calls).toEqual([]);
		},
	);

	it.each([
		["eth_getRawTransactionByHash", null],
		["debug_getRawTransaction", null],
		["debug_traceTransaction", "Transaction not found"],
	])(
		"answers %s only for transactions in the fork",
		async (method, missing) => {
			const request = { method, params: [ZERO_HASH] };
			const minedAt = (blockNumber: string | null) =>
				setup((args) =>
					args.method === "eth_getTransactionByHash" ? { blockNumber } : "0xup",
				);
			for (const blockNumber of ["0x3e9", null]) {
				const { provider, calls } = minedAt(blockNumber);
				const answer = provider.request(request);
				if (missing) await expect(answer).rejects.toThrow(missing);
				else expect(await answer).toBeNull();
				expect(calls).toHaveLength(1);
			}
			const { provider, calls } = minedAt("0x3e8");
			expect(await provider.request(request)).toBe("0xup");
			expect(calls.at(-1)).toEqual(request);
		},
	);

	it("traces a block by hash only up to the fork", async () => {
		const request = { method: "debug_traceBlockByHash", params: [ZERO_HASH] };
		const atHeight = (number: string) =>
			setup(({ method }) =>
				method === "eth_getBlockByHash" ? { number } : "0xup",
			).provider.request(request);
		await expect(atHeight("0x3e9")).rejects.toThrow("Block not found");
		expect(await atHeight("0x3e7")).toBe("0xup");
	});

	it("hides transactions that are pending on the live chain", async () => {
		const { provider } = setup(() => ({ blockNumber: null }));
		expect(
			await provider.request({
				method: "eth_getTransactionByHash",
				params: [ZERO_HASH],
			}),
		).toBeNull();
	});

	it.each(["eth_getTransactionByHash", "eth_getTransactionReceipt"])(
		"hides %s results mined after the fork",
		async (method) => {
			const params = [ZERO_HASH];
			const after = setup(() => ({ blockNumber: "0x3e9" }));
			expect(await after.provider.request({ method, params })).toBeNull();
			const at = setup(() => ({ blockNumber: "0x3e8" }));
			expect(await at.provider.request({ method, params })).toEqual({
				blockNumber: "0x3e8",
			});
		},
	);

	it.each([
		["eth_getBlockTransactionCountByHash", [ZERO_HASH]],
		["eth_getUncleCountByBlockHash", [ZERO_HASH]],
		["eth_getUncleByBlockHashAndIndex", [ZERO_HASH, "0x0"]],
		["eth_getHeaderByHash", [ZERO_HASH]],
		["eth_getRawTransactionByBlockHashAndIndex", [ZERO_HASH, "0x0"]],
	])("hides %s only after the fork", async (method, params) => {
		const lookup = { method: "eth_getBlockByHash", params: [ZERO_HASH, false] };
		const atHeight = (number: string) =>
			setup((args) => (args.method === lookup.method ? { number } : "0xup"));
		const after = atHeight("0x3e9");
		expect(await after.provider.request({ method, params })).toBeNull();
		expect(after.calls).toEqual([lookup]);
		const before = atHeight("0x3e7");
		expect(await before.provider.request({ method, params })).toBe("0xup");
		expect(before.calls).toEqual([lookup, { method, params }]);
	});

	it("keeps local writes off a sibling block when the fork hash is omitted", async () => {
		const canonical = `0x${"ab".repeat(32)}`;
		const { provider, calls } = setup(({ method }) => {
			if (method === "eth_getBlockByHash") return { number: "0x3e8" };
			if (method === "eth_getBlockByNumber") return { hash: canonical };
			return "0xup";
		});
		await provider.request({
			method: "anvil_setBalance",
			params: [ADDRESS, "0x42"],
		});
		const balance = (blockHash: string) =>
			provider.request({
				method: "eth_getBalance",
				params: [ADDRESS, { blockHash }],
			});
		expect(await balance(ZERO_HASH)).toBe("0xup");
		expect(calls).toContainEqual({
			method: "eth_getBlockByNumber",
			params: ["0x3e8", false],
		});
		const call = {
			method: "eth_call",
			params: [{ to: ADDRESS }, { blockHash: ZERO_HASH }],
		};
		await provider.request(call);
		expect(calls.at(-1)).toEqual(call);
		expect(await balance(`0x${"AB".repeat(32)}`)).toBe("0x42");
	});

	it("resolves block hashes against the fork point", async () => {
		let number = "0x3e9";
		const block = { blockHash: `0x${"ab".repeat(32)}` };
		const { provider } = setup(({ method }) => {
			if (method === "eth_getBlockByHash") return { number };
			if (method === "eth_getBlockByNumber") return { hash: block.blockHash };
			if (method === "eth_getLogs") return [{ blockNumber: number }];
			return "0xup";
		});
		const call = () =>
			provider.request({
				method: "eth_call",
				params: [{ to: ADDRESS }, block],
			});
		const balance = () =>
			provider.request({ method: "eth_getBalance", params: [ADDRESS, block] });

		await expect(call()).rejects.toThrow("Block not found");
		await expect(balance()).rejects.toThrow("Block not found");
		await expect(
			provider.request({ method: "eth_getLogs", params: [block] }),
		).rejects.toThrow("Block not found");
		number = "0x3e8";
		expect(await balance()).toBe("0xf0");
		number = "0x64";
		expect(await balance()).toBe("0xup");
		expect(await call()).toBe("0xup");
	});
});

describe("ForkProvider local writes in upstream execution", () => {
	const word = (value: string) => `0x${value.padStart(64, "0")}`;
	const call = { to: ADDRESS };

	async function setupWrites() {
		const context = setup();
		const send = (method: string, ...params: unknown[]) =>
			context.provider.request({ method, params });
		return { ...context, send };
	}

	it.each(["eth_call", "eth_estimateGas", "eth_createAccessList"])(
		"sends local writes as state overrides with %s",
		async (method) => {
			const { send, calls } = await setupWrites();
			await send("anvil_setBalance", ADDRESS, "0x64");
			await send("anvil_setNonce", ADDRESS, "0x7");
			await send("anvil_setCode", ADDRESS, "0x6001");
			await send("anvil_setStorageAt", ADDRESS, "0x1", word("2a"));
			await send(method, call, "latest");
			expect(calls).toEqual([
				{
					method,
					params: [
						call,
						"0x3e8",
						{
							[ADDRESS]: {
								balance: "0x64",
								nonce: "0x7",
								code: "0x6001",
								stateDiff: { [word("1")]: word("2a") },
							},
						},
					],
				},
			]);
		},
	);

	it("leaves calls before the fork alone", async () => {
		const { send, calls } = await setupWrites();
		await send("anvil_setBalance", ADDRESS, "0x64");
		await send("eth_call", call, "0x64");
		expect(calls).toEqual([{ method: "eth_call", params: [call, "0x64"] }]);
	});

	it("prefers the overrides of the caller", async () => {
		const { send, calls } = await setupWrites();
		const address = `0x${"ab".repeat(20)}`;
		await send("anvil_setBalance", address, "0x64");
		await send("anvil_setNonce", address, "0x7");
		await send("anvil_setStorageAt", address, "0x1", "0x2a");
		await send("eth_call", call, "latest", {
			[address.toUpperCase().replace("0X", "0x")]: {
				balance: "0x1",
				stateDiff: { [word("2")]: word("3") },
			},
		});
		await send("eth_call", call, "latest", { [address]: { state: {} } });
		expect(calls.map(({ params }) => (params as unknown[])[2])).toEqual([
			{
				[address]: {
					balance: "0x1",
					nonce: "0x7",
					stateDiff: { [word("1")]: word("2a"), [word("2")]: word("3") },
				},
			},
			{ [address]: { balance: "0x64", nonce: "0x7", state: {} } },
		]);
	});

	it("follows evm_revert", async () => {
		const { send, calls } = await setupWrites();
		const snapshot = await send("evm_snapshot");
		await send("anvil_setBalance", ADDRESS, "0x64");
		await send("evm_revert", snapshot);
		await send("eth_call", call, "latest");
		expect(calls).toEqual([
			{
				method: "eth_call",
				params: [call, "0x3e8", { [ADDRESS]: { balance: "0xf0" } }],
			},
		]);
	});
});
