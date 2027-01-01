/**
 * InMemoryProvider Tests
 *
 * Tests for the in-memory provider implementation:
 * - EIP-1193 request() method
 * - State management (accounts, storage, blocks)
 * - Mining modes (auto, interval, manual)
 * - Snapshot/revert functionality
 * - Anvil/Hardhat compatibility methods
 */

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { InMemoryProvider } from "./InMemoryProvider.js";

describe("InMemoryProvider", () => {
	let provider: InMemoryProvider;

	beforeEach(() => {
		provider = new InMemoryProvider({
			chainId: 1337,
			accounts: [
				{
					address: "0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0",
					balance: "0x56bc75e2d63100000", // 100 ETH
				},
				{
					address: "0x8626f6940E2eb28930eFb4CeF49B2d1F2C9C1199",
					balance: "0x56bc75e2d63100000", // 100 ETH
				},
			],
		});
	});

	afterEach(() => {
		provider.destroy();
	});

	const rpc = (method: string, ...params: unknown[]) =>
		provider.request({ method, params });
	const sendTransfer = () =>
		rpc("eth_sendTransaction", {
			from: "0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0",
			to: "0x8626f6940E2eb28930eFb4CeF49B2d1F2C9C1199",
			value: "0x1",
		});

	describe("Constructor", () => {
		it("creates provider with default options", () => {
			const p = new InMemoryProvider();
			expect(p).toBeDefined();
			p.destroy();
		});

		it("creates provider with custom chain ID", async () => {
			const chainId = await provider.request({ method: "eth_chainId" });
			expect(chainId).toBe("0x539"); // 1337
		});

		it("initializes accounts with balances", async () => {
			const balance = await provider.request({
				method: "eth_getBalance",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "latest"],
			});
			expect(balance).toBe("0x56bc75e2d63100000");
		});

		it("creates genesis block at 0", async () => {
			const blockNumber = await provider.request({ method: "eth_blockNumber" });
			expect(BigInt(blockNumber as string)).toBe(0n);
		});
	});

	describe("Network Methods", () => {
		it("eth_chainId returns chain ID", async () => {
			const result = await provider.request({ method: "eth_chainId" });
			expect(result).toBe("0x539");
		});

		it("net_version returns chain ID as string", async () => {
			const result = await provider.request({ method: "net_version" });
			expect(result).toBe("1337");
		});

		it("eth_syncing returns false", async () => {
			const result = await provider.request({ method: "eth_syncing" });
			expect(result).toBe(false);
		});

		it("web3_clientVersion returns version string", async () => {
			const result = await provider.request({ method: "web3_clientVersion" });
			expect(result).toBe("Voltaire/InMemoryProvider/1.0.0");
		});
	});

	describe("Block Methods", () => {
		it("eth_blockNumber returns current block", async () => {
			const result = await provider.request({ method: "eth_blockNumber" });
			expect(typeof result).toBe("string");
			expect((result as string).startsWith("0x")).toBe(true);
		});

		it("eth_getBlockByNumber returns block", async () => {
			const result = await provider.request({
				method: "eth_getBlockByNumber",
				params: ["latest", false],
			});
			expect(result).toBeDefined();
			// biome-ignore lint/suspicious/noExplicitAny: test assertion on dynamic RPC response
			expect((result as any).number).toBeDefined();
			// biome-ignore lint/suspicious/noExplicitAny: test assertion on dynamic RPC response
			expect((result as any).hash).toBeDefined();
		});

		it("eth_getBlockByNumber returns null for non-existent block", async () => {
			const result = await provider.request({
				method: "eth_getBlockByNumber",
				params: ["0xffffff", false],
			});
			expect(result).toBeNull();
		});

		it("eth_getBlockByHash returns block", async () => {
			const latestBlock = (await provider.request({
				method: "eth_getBlockByNumber",
				params: ["latest", false],
				// biome-ignore lint/suspicious/noExplicitAny: dynamic RPC response
			})) as any;

			const result = await provider.request({
				method: "eth_getBlockByHash",
				params: [latestBlock.hash, false],
			});
			expect(result).toBeDefined();
			// biome-ignore lint/suspicious/noExplicitAny: test assertion on dynamic RPC response
			expect((result as any).number).toBe(latestBlock.number);
		});

		it("eth_getBlockTransactionCountByNumber returns count", async () => {
			const result = await provider.request({
				method: "eth_getBlockTransactionCountByNumber",
				params: ["latest"],
			});
			expect(result).toBe("0x0");
		});
	});

	describe("Account Methods", () => {
		it("eth_accounts returns account addresses", async () => {
			const result = await provider.request({ method: "eth_accounts" });
			expect(Array.isArray(result)).toBe(true);
			expect((result as string[]).length).toBe(2);
		});

		it("eth_getBalance returns balance", async () => {
			const result = await provider.request({
				method: "eth_getBalance",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "latest"],
			});
			expect(result).toBe("0x56bc75e2d63100000");
		});

		it("eth_getBalance returns 0 for unknown address", async () => {
			const result = await provider.request({
				method: "eth_getBalance",
				params: ["0x0000000000000000000000000000000000000001", "latest"],
			});
			expect(result).toBe("0x0");
		});

		it("eth_getTransactionCount returns nonce", async () => {
			const result = await provider.request({
				method: "eth_getTransactionCount",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "latest"],
			});
			expect(result).toBe("0x0");
		});

		it("eth_getCode returns empty for EOA", async () => {
			const result = await provider.request({
				method: "eth_getCode",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "latest"],
			});
			expect(result).toBe("0x");
		});

		it("eth_getStorageAt returns storage value", async () => {
			// First set storage
			await provider.request({
				method: "hardhat_setStorageAt",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "0x0", "0x1234"],
			});

			const result = await provider.request({
				method: "eth_getStorageAt",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "0x0", "latest"],
			});
			expect(result).toBe(
				"0x0000000000000000000000000000000000000000000000000000000000001234",
			);
		});
	});

	describe("Transaction Methods", () => {
		it("eth_sendTransaction submits transaction", async () => {
			const result = await provider.request({
				method: "eth_sendTransaction",
				params: [
					{
						from: "0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0",
						to: "0x8626f6940E2eb28930eFb4CeF49B2d1F2C9C1199",
						value: "0xde0b6b3a7640000", // 1 ETH
					},
				],
			});
			expect(typeof result).toBe("string");
			expect((result as string).startsWith("0x")).toBe(true);
		});

		it("eth_sendTransaction auto-mines in auto mode", async () => {
			const blockBefore = await provider.request({ method: "eth_blockNumber" });

			await provider.request({
				method: "eth_sendTransaction",
				params: [
					{
						from: "0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0",
						to: "0x8626f6940E2eb28930eFb4CeF49B2d1F2C9C1199",
						value: "0x1",
					},
				],
			});

			const blockAfter = await provider.request({ method: "eth_blockNumber" });
			expect(Number(blockAfter as string)).toBeGreaterThan(
				Number(blockBefore as string),
			);
		});

		it.each([true, false])(
			"links submissions to blocks and receipts (automine %s)",
			async (auto) => {
				await rpc("evm_setAutomine", auto);
				const start = BigInt((await rpc("eth_blockNumber")) as string);
				const hashes = [await sendTransfer(), await sendTransfer()];
				expect(hashes[0]).not.toBe(hashes[1]);
				if (!auto) await rpc("evm_mine");

				const blocks = auto ? hashes.map((hash) => [hash]) : [hashes];
				for (const [i, transactions] of blocks.entries()) {
					const number = `0x${(start + BigInt(i + 1)).toString(16)}`;
					const block = (await rpc("eth_getBlockByNumber", number, false)) as {
						hash: string;
					};
					expect(block).toMatchObject({
						transactions,
						gasUsed: `0x${(21000 * transactions.length).toString(16)}`,
					});
					for (const [index, hash] of transactions.entries()) {
						const position = {
							blockHash: block.hash,
							blockNumber: number,
							transactionIndex: `0x${index}`,
						};
						expect(await rpc("eth_getTransactionByHash", hash)).toMatchObject({
							hash,
							...position,
						});
						expect(await rpc("eth_getTransactionReceipt", hash)).toMatchObject({
							transactionHash: hash,
							...position,
							cumulativeGasUsed: `0x${(21000 * (index + 1)).toString(16)}`,
						});
					}
				}
			},
		);

		it("eth_estimateGas returns gas estimate", async () => {
			const result = await provider.request({
				method: "eth_estimateGas",
				params: [
					{
						from: "0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0",
						to: "0x8626f6940E2eb28930eFb4CeF49B2d1F2C9C1199",
						value: "0x1",
					},
				],
			});
			expect(typeof result).toBe("string");
			expect(BigInt(result as string)).toBeGreaterThanOrEqual(21000n);
		});
	});

	describe("Call Methods", () => {
		it("eth_call returns empty for EOA", async () => {
			const result = await provider.request({
				method: "eth_call",
				params: [
					{
						to: "0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0",
						data: "0x12345678",
					},
					"latest",
				],
			});
			expect(result).toBe("0x");
		});

		it("eth_call returns empty for address without code", async () => {
			const result = await provider.request({
				method: "eth_call",
				params: [
					{
						to: "0x0000000000000000000000000000000000000001",
					},
					"latest",
				],
			});
			expect(result).toBe("0x");
		});
	});

	describe("Gas Methods", () => {
		it("eth_gasPrice returns base fee", async () => {
			const result = await provider.request({ method: "eth_gasPrice" });
			expect(result).toBe("0x3b9aca00"); // 1 gwei
		});

		it("eth_maxPriorityFeePerGas returns priority fee", async () => {
			const result = await provider.request({
				method: "eth_maxPriorityFeePerGas",
			});
			expect(result).toBe("0x3b9aca00"); // 1 gwei
		});

		it("eth_blobBaseFee returns blob fee", async () => {
			const result = await provider.request({ method: "eth_blobBaseFee" });
			expect(result).toBe("0x1");
		});

		it("eth_feeHistory returns fee history", async () => {
			const result = await provider.request({
				method: "eth_feeHistory",
				params: [4, "latest", [25, 75]],
			});
			expect(result).toBeDefined();
			// biome-ignore lint/suspicious/noExplicitAny: test assertion on dynamic RPC response
			expect((result as any).baseFeePerGas).toBeDefined();
		});
	});

	describe("Filter Methods", () => {
		it("eth_newBlockFilter creates filter", async () => {
			const result = await provider.request({ method: "eth_newBlockFilter" });
			expect(typeof result).toBe("string");
			expect((result as string).startsWith("0x")).toBe(true);
		});

		it("eth_newPendingTransactionFilter creates filter", async () => {
			const result = await provider.request({
				method: "eth_newPendingTransactionFilter",
			});
			expect(typeof result).toBe("string");
		});

		it("eth_newFilter creates log filter", async () => {
			const result = await provider.request({
				method: "eth_newFilter",
				params: [{ fromBlock: "latest" }],
			});
			expect(typeof result).toBe("string");
		});

		it("eth_getFilterChanges returns changes", async () => {
			const filterId = await provider.request({ method: "eth_newBlockFilter" });

			// Mine a block
			await provider.request({ method: "evm_mine" });

			const result = await provider.request({
				method: "eth_getFilterChanges",
				params: [filterId],
			});
			expect(Array.isArray(result)).toBe(true);
			expect((result as string[]).length).toBeGreaterThan(0);
		});

		it("eth_uninstallFilter removes filter", async () => {
			const filterId = await provider.request({ method: "eth_newBlockFilter" });
			const result = await provider.request({
				method: "eth_uninstallFilter",
				params: [filterId],
			});
			expect(result).toBe(true);
		});
	});

	describe("Mining Control", () => {
		it("evm_mine creates new block", async () => {
			const blockBefore = await provider.request({ method: "eth_blockNumber" });
			await provider.request({ method: "evm_mine" });
			const blockAfter = await provider.request({ method: "eth_blockNumber" });

			expect(Number(blockAfter as string)).toBe(
				Number(blockBefore as string) + 1,
			);
		});

		it("evm_setAutomine enables/disables automine", async () => {
			await provider.request({
				method: "evm_setAutomine",
				params: [false],
			});

			const blockBefore = await provider.request({ method: "eth_blockNumber" });

			await provider.request({
				method: "eth_sendTransaction",
				params: [
					{
						from: "0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0",
						to: "0x8626f6940E2eb28930eFb4CeF49B2d1F2C9C1199",
						value: "0x1",
					},
				],
			});

			const blockAfter = await provider.request({ method: "eth_blockNumber" });
			// Block should NOT have changed with automine disabled
			expect(blockAfter).toBe(blockBefore);

			// Now mine manually
			await provider.request({ method: "evm_mine" });
			const blockFinal = await provider.request({ method: "eth_blockNumber" });
			expect(Number(blockFinal as string)).toBeGreaterThan(
				Number(blockBefore as string),
			);
		});
	});

	describe("State Manipulation", () => {
		it("hardhat_setBalance sets account balance", async () => {
			await provider.request({
				method: "hardhat_setBalance",
				params: [
					"0x0000000000000000000000000000000000000001",
					"0xde0b6b3a7640000",
				],
			});

			const balance = await provider.request({
				method: "eth_getBalance",
				params: ["0x0000000000000000000000000000000000000001", "latest"],
			});
			expect(balance).toBe("0xde0b6b3a7640000");
		});

		it("anvil_setBalance sets account balance", async () => {
			await provider.request({
				method: "anvil_setBalance",
				params: [
					"0x0000000000000000000000000000000000000002",
					"0xde0b6b3a7640000",
				],
			});

			const balance = await provider.request({
				method: "eth_getBalance",
				params: ["0x0000000000000000000000000000000000000002", "latest"],
			});
			expect(balance).toBe("0xde0b6b3a7640000");
		});

		it("hardhat_setCode sets account code", async () => {
			await provider.request({
				method: "hardhat_setCode",
				params: ["0x0000000000000000000000000000000000000001", "0x6080604052"],
			});

			const code = await provider.request({
				method: "eth_getCode",
				params: ["0x0000000000000000000000000000000000000001", "latest"],
			});
			expect(code).toBe("0x6080604052");
		});

		it("hardhat_setNonce sets account nonce", async () => {
			await provider.request({
				method: "hardhat_setNonce",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "0x10"],
			});

			const nonce = await provider.request({
				method: "eth_getTransactionCount",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "latest"],
			});
			expect(nonce).toBe("0x10");
		});

		it("hardhat_setStorageAt sets storage", async () => {
			await provider.request({
				method: "hardhat_setStorageAt",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "0x5", "0xabcd"],
			});

			const storage = await provider.request({
				method: "eth_getStorageAt",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "0x5", "latest"],
			});
			expect(storage).toBe(
				"0x000000000000000000000000000000000000000000000000000000000000abcd",
			);
		});
	});

	describe("Snapshot/Revert", () => {
		it("evm_snapshot creates snapshot", async () => {
			const result = await provider.request({ method: "evm_snapshot" });
			expect(typeof result).toBe("string");
			expect((result as string).startsWith("0x")).toBe(true);
		});

		it("evm_revert restores state", async () => {
			// Create snapshot
			const snapshotId = await provider.request({ method: "evm_snapshot" });

			// Modify state
			await provider.request({
				method: "hardhat_setBalance",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "0x0"],
			});

			// Verify modification
			const balanceAfterModify = await provider.request({
				method: "eth_getBalance",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "latest"],
			});
			expect(balanceAfterModify).toBe("0x0");

			// Revert
			const reverted = await provider.request({
				method: "evm_revert",
				params: [snapshotId],
			});
			expect(reverted).toBe(true);

			// Verify restoration
			const balanceAfterRevert = await provider.request({
				method: "eth_getBalance",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "latest"],
			});
			expect(balanceAfterRevert).toBe("0x56bc75e2d63100000");
		});

		it("prunes discarded history and invalidates later snapshots", async () => {
			const retained = await sendTransfer();
			const height = await rpc("eth_blockNumber");
			const a = await rpc("evm_snapshot");
			const sameHeight = await rpc("evm_snapshot");
			const discarded = await sendTransfer();
			const block = (await rpc("eth_getBlockByNumber", "latest", false)) as {
				number: string;
				hash: string;
			};
			const b = await rpc("evm_snapshot");
			await rpc("evm_mine");

			expect(await rpc("evm_revert", a)).toBe(true);
			expect(await rpc("eth_blockNumber")).toBe(height);
			expect(await rpc("eth_getBlockByNumber", block.number, false)).toBeNull();
			expect(await rpc("eth_getBlockByHash", block.hash, false)).toBeNull();
			expect(await rpc("eth_getTransactionByHash", discarded)).toBeNull();
			expect(await rpc("eth_getTransactionReceipt", discarded)).toBeNull();
			expect(await rpc("eth_getTransactionReceipt", retained)).toMatchObject({
				blockNumber: height,
			});
			for (const id of [a, sameHeight, b]) {
				expect(await rpc("evm_revert", id)).toBe(false);
			}
			expect(await sendTransfer()).not.toBe(discarded);
		});

		it("restores pending transfers and the next block timestamp", async () => {
			await rpc("evm_setAutomine", false);
			const pending = await sendTransfer();
			const timestamp = await rpc("evm_increaseTime", 3600);
			const snapshot = await rpc("evm_snapshot");
			await rpc("evm_mine");
			const discarded = await sendTransfer();
			await rpc("evm_increaseTime", 7200);

			expect(await rpc("evm_revert", snapshot)).toBe(true);
			expect(await rpc("eth_getTransactionReceipt", pending)).toBeNull();
			await rpc("evm_mine");
			expect(await rpc("eth_getBlockByNumber", "latest", false)).toMatchObject({
				transactions: [pending],
				timestamp,
			});
			expect(await rpc("eth_getTransactionReceipt", pending)).toMatchObject({
				transactionHash: pending,
			});
			expect(await rpc("eth_getTransactionReceipt", discarded)).toBeNull();
		});

		it("evm_revert returns false for invalid snapshot", async () => {
			const result = await provider.request({
				method: "evm_revert",
				params: ["0xdeadbeef"],
			});
			expect(result).toBe(false);
		});
	});

	describe("Time Manipulation", () => {
		it("evm_increaseTime increases timestamp", async () => {
			const blockBefore = (await provider.request({
				method: "eth_getBlockByNumber",
				params: ["latest", false],
				// biome-ignore lint/suspicious/noExplicitAny: dynamic RPC response
			})) as any;
			const timestampBefore = BigInt(blockBefore.timestamp);

			await provider.request({
				method: "evm_increaseTime",
				params: [3600], // 1 hour
			});

			await provider.request({ method: "evm_mine" });

			const blockAfter = (await provider.request({
				method: "eth_getBlockByNumber",
				params: ["latest", false],
				// biome-ignore lint/suspicious/noExplicitAny: dynamic RPC response
			})) as any;
			const timestampAfter = BigInt(blockAfter.timestamp);

			expect(timestampAfter).toBeGreaterThanOrEqual(timestampBefore + 3600n);
		});

		it("evm_setNextBlockTimestamp sets next timestamp", async () => {
			const targetTimestamp = BigInt(Math.floor(Date.now() / 1000) + 10000);

			await provider.request({
				method: "evm_setNextBlockTimestamp",
				params: [Number(targetTimestamp)],
			});

			await provider.request({ method: "evm_mine" });

			const block = (await provider.request({
				method: "eth_getBlockByNumber",
				params: ["latest", false],
				// biome-ignore lint/suspicious/noExplicitAny: dynamic RPC response
			})) as any;

			expect(BigInt(block.timestamp)).toBe(targetTimestamp);
		});
	});

	describe("Coinbase", () => {
		it("eth_coinbase returns coinbase address", async () => {
			const result = await provider.request({ method: "eth_coinbase" });
			expect(result).toBe("0x0000000000000000000000000000000000000000");
		});

		it("hardhat_setCoinbase sets coinbase", async () => {
			await provider.request({
				method: "hardhat_setCoinbase",
				params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0"],
			});

			const result = await provider.request({ method: "eth_coinbase" });
			expect(result).toBe("0x742d35cc6634c0532925a3b844bc9e7595f0beb0");
		});
	});

	describe("Error Handling", () => {
		it("throws for unknown method", async () => {
			await expect(
				provider.request({ method: "eth_unknownMethod" }),
			).rejects.toMatchObject({
				code: -32601,
				message: "Method not found: eth_unknownMethod",
			});
		});

		it("throws for unsupported signing methods", async () => {
			await expect(
				provider.request({
					method: "eth_sign",
					params: ["0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0", "0xdeadbeef"],
				}),
			).rejects.toMatchObject({
				code: 4200,
			});
		});

		it("throws for debug methods", async () => {
			await expect(
				provider.request({
					method: "debug_traceTransaction",
					params: ["0x123"],
				}),
			).rejects.toMatchObject({
				code: 4200,
			});
		});

		it("throws for engine API", async () => {
			await expect(
				provider.request({
					method: "engine_newPayloadV1",
					params: [{}],
				}),
			).rejects.toMatchObject({
				code: 4200,
			});
		});
	});

	describe("EventEmitter Interface", () => {
		it("on() registers listener", () => {
			const listener = vi.fn();
			const result = provider.on("chainChanged", listener);
			expect(result).toBe(provider);
		});

		it("removeListener() removes listener", () => {
			const listener = vi.fn();
			provider.on("chainChanged", listener);
			const result = provider.removeListener("chainChanged", listener);
			expect(result).toBe(provider);
		});
	});

	describe("Misc Methods", () => {
		it("eth_getUncleCountByBlockHash returns 0", async () => {
			const latestBlock = (await provider.request({
				method: "eth_getBlockByNumber",
				params: ["latest", false],
				// biome-ignore lint/suspicious/noExplicitAny: dynamic RPC response
			})) as any;

			const result = await provider.request({
				method: "eth_getUncleCountByBlockHash",
				params: [latestBlock.hash],
			});
			expect(result).toBe("0x0");
		});

		it("eth_createAccessList returns empty list", async () => {
			const result = await provider.request({
				method: "eth_createAccessList",
				params: [
					{
						to: "0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0",
					},
				],
			});
			// biome-ignore lint/suspicious/noExplicitAny: dynamic RPC response
			expect((result as any).accessList).toEqual([]);
		});

		it("eth_getLogs returns empty array", async () => {
			const result = await provider.request({
				method: "eth_getLogs",
				params: [{ fromBlock: "latest" }],
			});
			expect(result).toEqual([]);
		});

		it("eth_getBlockReceipts returns receipts", async () => {
			const result = await provider.request({
				method: "eth_getBlockReceipts",
				params: ["latest"],
			});
			expect(Array.isArray(result)).toBe(true);
		});
	});
});

describe("InMemoryProvider block feeds", () => {
	it("yields every head mined between two polls", async () => {
		const provider = new InMemoryProvider({ mining: "manual" });
		const heads = provider.events.newHeads();
		const first = heads.next();
		for (let i = 0; i < 3; i++) await provider.request({ method: "evm_mine" });
		const numbers = [(await first).value, (await heads.next()).value];
		numbers.push((await heads.next()).value);
		expect(numbers.map((head) => (head as { number: string }).number)).toEqual([
			"0x1",
			"0x2",
			"0x3",
		]);
		provider.destroy();
	});

	it("yields replacement heads after evm_revert", async () => {
		const provider = new InMemoryProvider({ mining: "manual" });
		const snapshot = await provider.request({ method: "evm_snapshot" });
		await provider.request({ method: "evm_mine" });
		const heads = provider.events.newHeads();
		const next = heads.next();
		await provider.request({ method: "evm_revert", params: [snapshot] });
		await provider.request({ method: "evm_mine" });
		expect(((await next).value as { number: string }).number).toBe("0x1");
		provider.destroy();
	});

	it("eth_feeHistory covers the requested blocks plus the next base fee", async () => {
		const provider = new InMemoryProvider({
			mining: "manual",
			blockNumber: 10n,
			baseFeePerGas: 7n,
		});
		for (let i = 0; i < 3; i++) await provider.request({ method: "evm_mine" });
		expect(
			await provider.request({
				method: "eth_feeHistory",
				params: ["0x2", "0xc", [25, 75]],
			}),
		).toEqual({
			oldestBlock: "0xb",
			baseFeePerGas: ["0x7", "0x7", "0x7"],
			gasUsedRatio: [0, 0],
			reward: [
				["0x0", "0x0"],
				["0x0", "0x0"],
			],
		});
		// The range stops at the first block of the chain
		expect(
			await provider.request({
				method: "eth_feeHistory",
				params: ["0x64", "latest"],
			}),
		).toMatchObject({ oldestBlock: "0xa", gasUsedRatio: [0, 0, 0, 0] });
	});
});
