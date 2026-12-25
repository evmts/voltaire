/**
 * ForkProvider block selection, with an in-process FFI double.
 * The block payload matches the JSON written by blockchain/c_api.zig.
 */

import { describe, expect, it } from "vitest";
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

const ffi = {
	stateManager: {
		fork_backend_create: () => 1n,
		state_manager_create_with_fork: () => 1n,
		state_manager_get_balance_sync: (
			_handle: bigint,
			_address: string,
			out: Uint8Array,
		) => {
			out.set(new TextEncoder().encode("0xf0\0"));
			return 0;
		},
	},
	blockchain: {
		fork_block_cache_create: () => 1n,
		blockchain_create_with_fork: () => 1n,
		blockchain_has_block: () => false,
		blockchain_get_block_by_number: (
			_handle: bigint,
			number: bigint,
			out: Uint8Array,
		) => (number === FORK_BLOCK ? ffiBlock(out) : NOT_FOUND),
		blockchain_get_block_by_hash: () => NOT_FOUND,
	},
} as unknown as ForkProviderOptions["ffi"];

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
		ffi,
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
	])("pins %s %j to the fork block", async (method, params, expected) => {
		const { provider, calls } = setup();
		await provider.request({ method, params });
		expect(calls).toEqual([{ method, params: expected }]);
	});

	it.each([
		["eth_call", [{ to: ADDRESS }, "0x64"]],
		["eth_getLogs", [{ blockHash: ZERO_HASH }]],
		["eth_getTransactionByHash", [ZERO_HASH]],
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
