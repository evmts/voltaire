import { describe, expect, it, vi } from "vitest";
import { calculateBlobBaseFee } from "../FeeMarket/calculateBlobBaseFee.js";
import { FeeOracle } from "./FeeOracle.js";

describe("FeeOracle", () => {
	it("requests eth_feeHistory with hex blockCount and computes blobBaseFee from excessBlobGas", async () => {
		const request = vi.fn(async ({ method, params }) => {
			if (method === "eth_gasPrice") return "0x3b9aca00"; // 1 gwei
			if (method === "eth_getBlockByNumber") {
				return {
					number: "0x10",
					baseFeePerGas: "0x77359400", // 2 gwei
					excessBlobGas: "0x60000", // 393216
				};
			}
			if (method === "eth_feeHistory") {
				expect(params).toEqual(["0x4", "latest", [50]]);
				return {
					reward: [["0x0"], ["0x0"]],
				};
			}
			throw new Error(`Unexpected method: ${method}`);
		});

		const oracle = FeeOracle({ provider: { request } });
		const feeData = await oracle.getFeeData();

		expect(feeData.gasPrice).toBe(1_000_000_000n);
		expect(feeData.baseFeePerGas).toBe(2_000_000_000n);
		expect(feeData.maxPriorityFeePerGas).toBe(0n);
		expect(feeData.maxFeePerGas).toBe(4_000_000_000n);
		expect(feeData.blobBaseFee).toBe(calculateBlobBaseFee(0x60000n));
		expect(feeData.blockNumber).toBe(16n);

		// Preserves 0n priority fee via ?? instead of clobbering to 1 gwei
		const est = await oracle.estimateEip1559Fees({ priority: "medium" });
		expect(est.maxPriorityFeePerGas).toBe(0n);
		expect(est.maxFeePerGas).toBe(2_500_000_000n);
	});

	it("falls back to gasPrice on non-EIP-1559 chains", async () => {
		const request = vi.fn(async ({ method }) => {
			if (method === "eth_gasPrice") return "0x3b9aca00";
			if (method === "eth_getBlockByNumber") return { number: "0x1" };
			throw new Error("eth_feeHistory unsupported");
		});

		const oracle = FeeOracle({ provider: { request } });
		const est = await oracle.estimateEip1559Fees({ priority: "high" });
		expect(est.maxFeePerGas).toBe(1_500_000_000n);
		expect(est.maxPriorityFeePerGas).toBe(1_500_000_000n);
	});

	it("watchFees detaches abort listener on unsubscribe", async () => {
		const controller = new AbortController();
		const removeSpy = vi.spyOn(controller.signal, "removeEventListener");
		const request = vi.fn(async ({ method }) => {
			if (method === "eth_gasPrice") return "0x1";
			if (method === "eth_getBlockByNumber") return { number: "0x1" };
			return null;
		});

		const oracle = FeeOracle({ provider: { request } });
		const unsubscribe = oracle.watchFees(() => {}, {
			pollingInterval: 60_000,
			signal: controller.signal,
		});
		unsubscribe();
		expect(removeSpy).toHaveBeenCalledWith("abort", expect.any(Function));
	});
});
