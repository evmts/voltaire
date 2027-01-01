import { describe, expect, it, vi } from "vitest";
import { hash } from "../../crypto/Keccak256/hash.js";
import { Address } from "../Address/index.js";
import { keccak256String } from "../Hash/index.js";
import * as Hex from "../Hex/index.js";
import { GetSelector as GetEventSelector } from "./event/index.js";
import { GetSelector as GetFunctionSelector } from "./function/index.js";
import { Abi } from "./index.js";

vi.mock("../../crypto/Keccak256/hash.js", async (importOriginal) => {
	const actual =
		await importOriginal<typeof import("../../crypto/Keccak256/hash.js")>();
	return { hash: vi.fn(actual.hash) };
});

/** Number of keccak256 calls made by `run`. */
function countHashes(run: () => unknown): number {
	vi.mocked(hash).mockClear();
	run();
	return vi.mocked(hash).mock.calls.length;
}

type Param = { type: string; name: string; components?: Param[] };

const params = (...types: string[]): Param[] =>
	types.map((type, i) => ({ type, name: `p${i}` }));

const fn = (name: string, inputs: Param[]) => ({
	type: "function" as const,
	name,
	stateMutability: "nonpayable" as const,
	inputs,
	outputs: [],
});

const transferEvent = () => ({
	type: "event" as const,
	name: "Transfer",
	inputs: [
		{ type: "address", name: "from", indexed: true },
		{ type: "address", name: "to", indexed: true },
		{ type: "uint256", name: "value" },
	],
});

const exactInputSingle = () =>
	fn("exactInputSingle", [
		{
			type: "tuple",
			name: "params",
			components: params(
				"address",
				"address",
				"uint24",
				"address",
				"uint256",
				"uint256",
				"uint256",
				"uint160",
			),
		},
	]);

const selectorHex = (item: ReturnType<typeof fn>) =>
	Hex.fromBytes(Abi.Function.getSelector(item));

const uncachedFunctionSelector = GetFunctionSelector({ keccak256String });
const uncachedEventSelector = GetEventSelector({ keccak256String });

// Decoded addresses come back as lowercase hex
const toHex = "0x742d35cc6634c0532925a3b844bc9e7595f251e3";
const to = Address(toHex);
const TRANSFER_TOPIC =
	"0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef";

describe("ABI selector cache", () => {
	describe("hash count", () => {
		it("hashes a function signature once across encode and decode", () => {
			const abi = Abi([fn("transfer", params("address", "uint256"))]);
			const roundTrip = () => abi.decodeData(abi.encode("transfer", [to, 1n]));

			expect(countHashes(roundTrip)).toBe(1);
			expect(countHashes(roundTrip)).toBe(0);
		});

		it.each([1, 50])(
			"decodeData on %i functions stops hashing once warm",
			(size) => {
				const abi = Abi(
					Array.from({ length: size }, (_, i) =>
						fn(`f${i}`, params("uint256")),
					),
				);
				const data = abi.encode(`f${size - 1}`, [7n]);

				expect(countHashes(() => abi.decodeData(data))).toBe(size - 1);
				expect(countHashes(() => abi.decodeData(data))).toBe(0);
			},
		);

		it("hashes an event signature once across parseLogs calls", () => {
			const event = transferEvent();
			const log = {
				data: Abi.encodeParameters([{ type: "uint256" }], [5n]),
				topics: Abi.Event.encodeTopics(event, { from: to, to }) as Uint8Array[],
			};
			const abi = Abi([event]);

			expect(countHashes(() => abi.parseLogs([log, log]))).toBe(1);
			expect(countHashes(() => abi.parseLogs([log, log]))).toBe(0);
			expect(abi.parseLogs([log])).toEqual([
				{ eventName: "Transfer", args: { from: toHex, to: toHex, value: 5n } },
			]);
		});
	});

	describe("same bytes as the uncached factory", () => {
		it.each([
			["0xa9059cbb", fn("transfer", params("address", "uint256"))],
			["0x70a08231", fn("balanceOf", params("address"))],
			// Overloads share a name but not a selector
			[
				"0x42842e0e",
				fn("safeTransferFrom", params("address", "address", "uint256")),
			],
			[
				"0xb88d4fde",
				fn(
					"safeTransferFrom",
					params("address", "address", "uint256", "bytes"),
				),
			],
			["0x414bf389", exactInputSingle()],
		])("function selector %s, cold and warm", (expected, item) => {
			for (let call = 0; call < 2; call++) {
				const selector = Abi.Function.getSelector(item);
				expect(Hex.fromBytes(selector)).toBe(expected);
				expect(selector).toStrictEqual(uncachedFunctionSelector(item));
			}
		});

		it("event selector, cold and warm", () => {
			const event = transferEvent();
			for (let call = 0; call < 2; call++) {
				const selector = Abi.Event.getSelector(event);
				expect(Hex.fromBytes(selector)).toBe(TRANSFER_TOPIC);
				expect(selector).toStrictEqual(uncachedEventSelector(event));
			}
		});
	});

	describe("invalidation", () => {
		it("follows in-place edits of name, type and nested component", () => {
			const item = exactInputSingle();
			expect(selectorHex(item)).toBe("0x414bf389");

			const nested = item.inputs[0]?.components?.[2] as Param;
			nested.type = "uint8";
			expect(Abi.Function.getSelector(item)).toEqual(
				uncachedFunctionSelector(item),
			);
			expect(selectorHex(item)).not.toBe("0x414bf389");

			item.inputs = params("address", "uint256");
			item.name = "transfer";
			expect(selectorHex(item)).toBe("0xa9059cbb");
			item.name = "approve";
			expect(selectorHex(item)).toBe("0x095ea7b3");
		});

		it("decodeData matches an edited item by its new selector only", () => {
			const item = fn("transfer", params("address", "uint256"));
			const abi = Abi([item]);
			const transferData = abi.encode("transfer", [to, 1n]);
			expect(abi.decodeData(transferData).functionName).toBe("transfer");

			item.name = "approve";
			expect(() => abi.decodeData(transferData)).toThrow(
				"Function with selector 0xa9059cbb not found in ABI",
			);
			expect(abi.decodeData(abi.encode("approve", [to, 1n]))).toEqual({
				functionName: "approve",
				args: [toHex, 1n],
			});
		});
	});

	it("does not expose the cached bytes to callers", () => {
		const item = fn("transfer", params("address", "uint256"));
		const event = transferEvent();
		Abi.Function.getSelector(item).fill(0);
		Abi.Event.getSelector(event).fill(0);

		expect(selectorHex(item)).toBe("0xa9059cbb");
		expect(Hex.fromBytes(Abi.Event.getSelector(event))).toBe(TRANSFER_TOPIC);
	});

	it("accepts frozen items and leaves them untouched", () => {
		const item = Object.freeze(fn("transfer", params("address", "uint256")));
		const keys = Reflect.ownKeys(item);

		expect(selectorHex(item)).toBe("0xa9059cbb");
		expect(countHashes(() => selectorHex(item))).toBe(0);
		expect(Reflect.ownKeys(item)).toEqual(keys);
	});

	it("throws the same error as the uncached factory for malformed items", () => {
		const errorOf = (run: () => unknown) => {
			try {
				run();
			} catch (error) {
				return error;
			}
			return undefined;
		};

		for (const bad of [undefined, null, 1, {}, { name: "f", inputs: [null] }]) {
			const expected = errorOf(() => uncachedFunctionSelector(bad));
			expect(expected).toBeInstanceOf(TypeError);
			expect(errorOf(() => Abi.Function.getSelector(bad as never))).toEqual(
				expected,
			);
		}
	});
});
