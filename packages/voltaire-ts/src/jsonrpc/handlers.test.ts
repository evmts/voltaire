import { describe, expect, it, vi } from "vitest";
import type { Block } from "../blockchain/Blockchain/index.js";
import * as Address from "../primitives/Address/index.js";
import { createRpcHandler, type HandlerDependencies } from "./handlers.js";
import { JsonRpcErrorCode } from "./types.js";

function makeBlock(overrides: Partial<Block> = {}): Block {
	return {
		number: 10n,
		hash: `0x${"aa".repeat(32)}` as Block["hash"],
		parentHash: `0x${"00".repeat(32)}` as Block["parentHash"],
		ommersHash: `0x${"11".repeat(32)}` as Block["ommersHash"],
		beneficiary: `0x${"22".repeat(20)}` as Block["beneficiary"],
		stateRoot: `0x${"33".repeat(32)}` as Block["stateRoot"],
		transactionsRoot: `0x${"44".repeat(32)}` as Block["transactionsRoot"],
		receiptsRoot: `0x${"55".repeat(32)}` as Block["receiptsRoot"],
		logsBloom: `0x${"00".repeat(256)}` as Block["logsBloom"],
		difficulty: 0n,
		gasLimit: 30_000_000n,
		gasUsed: 21_000n,
		timestamp: 1_700_000_000n,
		extraData: "0x" as Block["extraData"],
		mixHash: `0x${"66".repeat(32)}` as Block["mixHash"],
		nonce: 0n,
		baseFeePerGas: 0n,
		totalDifficulty: 0n,
		blobGasUsed: 0n,
		excessBlobGas: 0n,
		...overrides,
	};
}

function makeDeps(
	overrides: Partial<HandlerDependencies> = {},
): HandlerDependencies {
	const block = makeBlock();
	return {
		getBalance: vi.fn(async () => 0x1234n),
		getNonce: vi.fn(async () => 7n),
		getCode: vi.fn(async () => new Uint8Array([0x60, 0x00, 0xf3])),
		getStorage: vi.fn(async () => 0x2an),
		getBlockByNumber: vi.fn(async () => block),
		getBlockByHash: vi.fn(async () => block),
		getHeadBlockNumber: vi.fn(async () => 10n),
		...overrides,
	};
}

const VALID_ADDR = "0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0";
const VALID_HASH = `0x${"aa".repeat(32)}`;

describe("createRpcHandler", () => {
	it("dispatches account state methods and formats hex outputs", async () => {
		const deps = makeDeps();
		const handler = createRpcHandler(deps);

		expect(await handler.handle("eth_getBalance", [VALID_ADDR, "latest"])).toBe(
			"0x1234",
		);
		expect(
			await handler.handle("eth_getTransactionCount", [VALID_ADDR, "latest"]),
		).toBe("0x7");
		expect(await handler.handle("eth_getCode", [VALID_ADDR, "latest"])).toBe(
			"0x6000f3",
		);
		expect(
			await handler.handle("eth_getStorageAt", [VALID_ADDR, "0x1", "latest"]),
		).toBe(`0x${"0".repeat(62)}2a`);
		expect(deps.getBalance).toHaveBeenCalledWith(Address.Address(VALID_ADDR));
	});

	it("preserves zero bigint block fields (baseFeePerGas, blobGasUsed, excessBlobGas)", async () => {
		const deps = makeDeps();
		const handler = createRpcHandler(deps);

		expect(await handler.handle("eth_blockNumber", [])).toBe("0xa");

		const block = (await handler.handle("eth_getBlockByNumber", [
			"latest",
			false,
		])) as Record<string, unknown>;
		expect(block.baseFeePerGas).toBe("0x0");
		expect(block.totalDifficulty).toBe("0x0");
		expect(block.blobGasUsed).toBe("0x0");
		expect(block.excessBlobGas).toBe("0x0");
		expect(block.number).toBe("0xa");

		const byHash = (await handler.handle("eth_getBlockByHash", [
			VALID_HASH,
			false,
		])) as Record<string, unknown>;
		expect(byHash.hash).toBe(VALID_HASH);

		const earliest = await handler.handle("eth_getBlockByNumber", ["earliest"]);
		expect(earliest).not.toBeNull();
		expect(deps.getBlockByNumber).toHaveBeenLastCalledWith(0n);
	});

	it("returns INVALID_PARAMS (-32602) on malformed parameters", async () => {
		const handler = createRpcHandler(makeDeps());

		await expect(
			handler.handle("eth_getBalance", ["not-an-address"]),
		).rejects.toMatchObject({ code: JsonRpcErrorCode.INVALID_PARAMS });

		await expect(
			handler.handle("eth_getStorageAt", [VALID_ADDR, "not-hex"]),
		).rejects.toMatchObject({ code: JsonRpcErrorCode.INVALID_PARAMS });

		await expect(
			handler.handle("eth_getBlockByNumber", ["invalid-tag"]),
		).rejects.toMatchObject({ code: JsonRpcErrorCode.INVALID_PARAMS });

		await expect(
			handler.handle("eth_getBlockByHash", ["0x1234"]),
		).rejects.toMatchObject({ code: JsonRpcErrorCode.INVALID_PARAMS });

		await expect(
			handler.handle("eth_blockNumber", { named: true }),
		).rejects.toMatchObject({ code: JsonRpcErrorCode.INVALID_PARAMS });
	});

	it("returns METHOD_NOT_FOUND (-32601) for unknown methods", async () => {
		const handler = createRpcHandler(makeDeps());

		await expect(handler.handle("eth_doesNotExist", [])).rejects.toMatchObject({
			code: JsonRpcErrorCode.METHOD_NOT_FOUND,
		});
	});
});
