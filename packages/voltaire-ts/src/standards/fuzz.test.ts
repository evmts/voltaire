import { describe, expect, it } from "vitest";
import * as Abi from "../primitives/Abi/index.js";
import { Address } from "../primitives/Address/index.js";
import {
	AMSTERDAM,
	BOGOTA,
	Hardfork,
	MERGE,
	PETERSBURG,
} from "../primitives/Hardfork/index.js";
import * as Hex from "../primitives/Hex/index.js";
import * as Uint256 from "../primitives/Uint/index.js";
import * as ERC20 from "./ERC20.js";
import * as ERC165 from "./ERC165.js";
import * as ERC721 from "./ERC721.js";
import * as ERC1155 from "./ERC1155.js";

/**
 * Deterministic adversarial fuzz tests for ERC-165, ERC-20, ERC-1155 ABI
 * word-padding invariants and 21-fork Hardfork total-order / alias invariants.
 */

function makeRng(seed: number): () => number {
	let state = seed >>> 0;
	return () => {
		state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
		return state;
	};
}

function randomBytes(nextU32: () => number, len: number): Uint8Array {
	const out = new Uint8Array(len);
	for (let i = 0; i < len; i++) {
		out[i] = (nextU32() >>> 24) & 0xff;
	}
	return out;
}

function toHexWord(value: bigint): string {
	return value.toString(16).padStart(64, "0");
}

function randomAsciiString(nextU32: () => number, len: number): string {
	let out = "";
	for (let i = 0; i < len; i++) {
		out += String.fromCharCode(32 + (nextU32() % 95));
	}
	return out;
}

const erc165Abi = Abi.Abi([
	{
		type: "function",
		name: "supportsInterface",
		stateMutability: "view",
		inputs: [{ type: "bytes4", name: "interfaceId" }],
		outputs: [{ type: "bool" }],
	},
] as const);

const erc1155Abi = Abi.Abi([
	{
		type: "function",
		name: "safeTransferFrom",
		stateMutability: "nonpayable",
		inputs: [
			{ type: "address", name: "from" },
			{ type: "address", name: "to" },
			{ type: "uint256", name: "id" },
			{ type: "uint256", name: "value" },
			{ type: "bytes", name: "data" },
		],
		outputs: [],
	},
] as const);

function assertHardforkPair(
	a: ReturnType<typeof Hardfork.allIds>[number],
	i: number,
	b: ReturnType<typeof Hardfork.allIds>[number],
	j: number,
): void {
	expect(Hardfork.isBefore(a, b)).toBe(i < j);
	expect(Hardfork.isAtLeast(a, b)).toBe(i >= j);
	expect(Hardfork.isBefore(a, b)).toBe(!Hardfork.isAtLeast(a, b));
	if (i <= j && Hardfork.hasEIP4844(a)) {
		expect(Hardfork.hasEIP4844(b)).toBe(true);
	}
}

describe("Standards & Hardfork Deterministic Fuzz Suite", () => {
	it("ERC-165 encodeSupportsInterface right-pads bytes4 matching canonical ABI across 256 random IDs", () => {
		const nextU32 = makeRng(0x1650_0001);
		for (let i = 0; i < 256; i++) {
			const idBytes = randomBytes(nextU32, 4);
			const idHex = Hex.fromBytes(idBytes);
			const encoded = ERC165.encodeSupportsInterface(idHex);
			const canonical = Hex.fromBytes(
				erc165Abi.encode("supportsInterface", [idBytes]),
			);
			expect(encoded).toBe(canonical);
			expect(encoded.length).toBe(74);
			expect(encoded.slice(10, 18)).toBe(idHex.slice(2));
			expect(encoded.slice(18)).toBe("0".repeat(56));
		}
	});

	it("ERC-1155 encodeSafeTransferFrom matches canonical ABI across 256 random payloads", () => {
		const nextU32 = makeRng(0x1155_0002);
		for (let i = 0; i < 256; i++) {
			const from = Address.fromBytes(randomBytes(nextU32, 20));
			const to = Address.fromBytes(randomBytes(nextU32, 20));
			const id = Uint256.from((BigInt(nextU32()) << 32n) | BigInt(nextU32()));
			const amount = Uint256.from(
				(BigInt(nextU32()) << 32n) | BigInt(nextU32()),
			);
			const dataLen = nextU32() % 130;
			const data = randomBytes(nextU32, dataLen);

			const encoded = ERC1155.encodeSafeTransferFrom(
				from,
				to,
				id,
				amount,
				data,
			);
			const canonical = Hex.fromBytes(
				erc1155Abi.encode("safeTransferFrom", [
					Address.toHex(from),
					Address.toHex(to),
					id,
					amount,
					data,
				]),
			);
			expect(encoded).toBe(canonical);
			expect((encoded.length - 10) % 64).toBe(0);
		}
	});

	it("ERC-20 decodeString honors arbitrary word-aligned ABI byte offsets across 256 cases", () => {
		const nextU32 = makeRng(0x2000_0003);
		const offsets = [0x20, 0x40, 0x60, 0x80, 0xa0];
		for (let i = 0; i < 256; i++) {
			const offset = offsets[i % offsets.length] ?? 0x20;
			const strLen = nextU32() % 97;
			const text = randomAsciiString(nextU32, strLen);
			const utf8 = new TextEncoder().encode(text);
			const padWords = (offset - 32) / 32;
			const paddedDataLen = Math.ceil(utf8.length / 32) * 64;
			const bodyHex = Hex.fromBytes(utf8).slice(2).padEnd(paddedDataLen, "0");

			const abiHex =
				`0x${toHexWord(BigInt(offset))}` +
				"0".repeat(padWords * 64) +
				toHexWord(BigInt(utf8.length)) +
				bodyHex;

			expect(ERC20.decodeString(abiHex)).toBe(text);
		}
	});

	it("Hardfork satisfies strict total-order, bijection, and feature-gate monotonicity across all 21 forks", () => {
		const all = Hardfork.allIds();
		expect(all.length).toBe(21);

		for (const [i, a] of all.entries()) {
			expect(Hardfork.fromString(Hardfork.toString(a))).toBe(a);
			expect(Hardfork.isAtLeast(a, a)).toBe(true);
			expect(Hardfork.isBefore(a, a)).toBe(false);
			for (const [j, b] of all.entries()) {
				assertHardforkPair(a, i, b, j);
			}
		}

		expect(Hardfork.fromString("constantinoplefix")).toBe(PETERSBURG);
		expect(Hardfork.fromString("paris")).toBe(MERGE);
		expect(Hardfork.fromString("glamsterdam")).toBe(AMSTERDAM);
		expect(Hardfork.fromString("hegota")).toBe(BOGOTA);
	});

	it("ERC-165 detectInterfaces rejects non-compliant fallback returning true for 0xffffffff", async () => {
		const alwaysTrueProvider = {
			request: async () =>
				"0x0000000000000000000000000000000000000000000000000000000000000001",
		};
		expect(
			await ERC165.detectInterfaces(
				alwaysTrueProvider,
				"0x1111111111111111111111111111111111111111",
			),
		).toEqual([]);

		expect(() => ERC165.encodeSupportsInterface("0x1234")).toThrow();
		expect(() => ERC165.encodeSupportsInterface("0xzzzzzzzz")).toThrow();
		expect(() =>
			ERC165.decodeSupportsInterface(
				"0x0000000000000000000000000000000000000000000000000000000000000002",
			),
		).toThrow();
		expect(() => ERC165.decodeSupportsInterface("0x01")).toThrow();
	});

	it("ERC-20 / ERC-721 / ERC-1155 enforce strict ABI words, ranges, and case-insensitive topics", () => {
		const addr = Address.fromHex("0x1111111111111111111111111111111111111111");
		// Negative / overflow uint256 encoding rejected
		expect(() => ERC20.encodeTransfer(addr, -1n as never)).toThrow();
		expect(() => ERC721.encodeOwnerOf((1n << 256n) as never)).toThrow();
		expect(() => ERC1155.encodeURI(-5n as never)).toThrow();

		// Case-insensitive event topic0 matching
		const decoded20 = ERC20.decodeTransferEvent({
			topics: [
				ERC20.EVENTS.Transfer.toUpperCase(),
				"0x0000000000000000000000001111111111111111111111111111111111111111",
				"0x0000000000000000000000002222222222222222222222222222222222222222",
			],
			data: "0x000000000000000000000000000000000000000000000000000000000000000a",
		});
		expect(decoded20.value).toBe(10n);

		// Dirty upper 12 bytes in address rejected
		expect(() =>
			ERC20.decodeAddress(
				"0x0000000000000000000000011111111111111111111111111111111111111111",
			),
		).toThrow();
		expect(() => ERC20.decodeAddress("0x1234")).toThrow();

		// Decimals > 255 rejected
		expect(() =>
			ERC20.decodeDecimals(
				"0x0000000000000000000000000000000000000000000000000000000000000100",
			),
		).toThrow();

		// Malformed / truncated / huge-offset decodeString rejected
		expect(() => ERC20.decodeString("0x")).toThrow();
		expect(() =>
			ERC20.decodeString(`0x${"ff".repeat(32)}${"00".repeat(32)}`),
		).toThrow();
		expect(() =>
			ERC20.decodeString(
				"0x0000000000000000000000000000000000000000000000000000000000000020" +
					"00000000000000000000000000000000000000000000000000000000000000ff",
			),
		).toThrow();

		// Truncated TransferSingle data rejected
		expect(() =>
			ERC1155.decodeTransferSingleEvent({
				topics: [
					ERC1155.EVENTS.TransferSingle,
					"0x0000000000000000000000001111111111111111111111111111111111111111",
					"0x0000000000000000000000002222222222222222222222222222222222222222",
					"0x0000000000000000000000003333333333333333333333333333333333333333",
				],
				data: "0x0000000000000000000000000000000000000000000000000000000000000001",
			}),
		).toThrow();
	});
});
