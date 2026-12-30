/**
 * Gas and availability rules that changed between hardforks.
 */
import { describe, expect, it } from "vitest";
import { Address } from "../primitives/Address/index.js";
import * as Hardfork from "../primitives/Hardfork/index.js";
import { exp } from "./arithmetic/0x0a_EXP.js";
import { handler_0x44_DIFFICULTY } from "./block/0x44_DIFFICULTY.js";
import { handler_0x47_SELFBALANCE } from "./block/0x47_SELFBALANCE.js";
import { handler_0x48_BASEFEE } from "./block/0x48_BASEFEE.js";
import { from } from "./Frame/from.js";
import { createMemoryHost } from "./Host/createMemoryHost.js";
import { sload } from "./storage/handlers/0x54_SLOAD.js";
import { sstore } from "./storage/handlers/0x55_SSTORE.js";

const GAS = 1_000_000n;
const address = Address.fromHex("0x1111111111111111111111111111111111111111");
const frameOn = (hardfork?: Hardfork.HardforkType) =>
	from({ address, gas: GAS, hardfork });

describe("SLOAD gas for the first and second read of a slot", () => {
	it.each([
		[Hardfork.FRONTIER, 50n, 50n],
		[Hardfork.HOMESTEAD, 50n, 50n],
		[Hardfork.TANGERINE_WHISTLE, 200n, 200n], // EIP-150
		[Hardfork.PETERSBURG, 200n, 200n],
		[Hardfork.ISTANBUL, 800n, 800n], // EIP-1884
		[Hardfork.BERLIN, 2100n, 100n], // EIP-2929
		[Hardfork.OSAKA, 2100n, 100n],
		[undefined, 2100n, 100n],
	])("%s: %s, then %s", (hardfork, first, second) => {
		const frame = frameOn(hardfork);
		const host = createMemoryHost();
		const read = () => {
			const before = frame.gasRemaining;
			frame.stack.push(1n);
			expect(sload(frame, host)).toBeNull();
			return before - frame.gasRemaining;
		};
		expect([read(), read()]).toEqual([first, second]);
	});
});

describe("SSTORE gas and refund", () => {
	/** Writes each value to a slot that starts at `original`. */
	const write = (
		hardfork: Hardfork.HardforkType,
		original: bigint,
		values: bigint[],
	) => {
		const frame = frameOn(hardfork);
		const host = createMemoryHost();
		host.setStorage(address, 1n, original);
		const costs = values.map((value) => {
			const before = frame.gasRemaining;
			frame.stack.push(value, 1n);
			expect(sstore(frame, host)).toBeNull();
			return before - frame.gasRemaining;
		});
		return { costs, refund: frame.gasRefunds ?? 0n };
	};

	it.each([Hardfork.FRONTIER, Hardfork.BYZANTIUM, Hardfork.PETERSBURG])(
		"%s: 20000 to fill an empty slot, 5000 for any other write",
		(hardfork) => {
			expect(write(hardfork, 0n, [0n, 5n, 5n, 6n, 0n])).toEqual({
				costs: [5000n, 20000n, 5000n, 5000n, 5000n],
				refund: 15000n,
			});
		},
	);

	it("constantinople: EIP-1283 charges 200 to rewrite a changed slot", () => {
		expect(write(Hardfork.CONSTANTINOPLE, 0n, [0n, 5n, 6n, 0n])).toEqual({
			costs: [200n, 20000n, 200n, 200n],
			refund: 19800n,
		});
		expect(write(Hardfork.CONSTANTINOPLE, 7n, [0n, 7n])).toEqual({
			costs: [5000n, 200n],
			refund: 4800n,
		});
	});

	it("istanbul: EIP-2200 charges 800 to rewrite a changed slot", () => {
		expect(write(Hardfork.ISTANBUL, 0n, [0n, 5n, 6n, 0n])).toEqual({
			costs: [800n, 20000n, 800n, 800n],
			refund: 19200n,
		});
		expect(write(Hardfork.ISTANBUL, 7n, [0n, 7n])).toEqual({
			costs: [5000n, 800n],
			refund: 4200n,
		});
	});
});

describe("EXP gas for a two-byte exponent", () => {
	it.each([
		[Hardfork.HOMESTEAD, 30n],
		[Hardfork.TANGERINE_WHISTLE, 30n],
		[Hardfork.SPURIOUS_DRAGON, 110n], // EIP-160
		[undefined, 110n],
	])("%s: %s", (hardfork, cost) => {
		const frame = frameOn(hardfork);
		frame.stack.push(0x100n, 2n);
		expect(exp(frame)).toBeNull();
		expect(GAS - frame.gasRemaining).toBe(cost);
	});
});

describe("block opcodes", () => {
	it.each([
		[
			"SELFBALANCE",
			handler_0x47_SELFBALANCE,
			Hardfork.PETERSBURG,
			Hardfork.ISTANBUL,
		],
		["BASEFEE", handler_0x48_BASEFEE, Hardfork.BERLIN, Hardfork.LONDON],
	] as const)(
		"%s is invalid before its fork",
		(_name, handler, before, from) => {
			expect(handler(frameOn(before))).toEqual({ type: "InvalidOpcode" });
			expect(handler(frameOn(from))).toBeNull();
			expect(handler(frameOn())).toBeNull();
		},
	);

	it("DIFFICULTY becomes PREVRANDAO at the Merge", () => {
		const read = (hardfork?: Hardfork.HardforkType) => {
			const frame = frameOn(hardfork);
			frame.blockDifficulty = 99n;
			frame.blockPrevrandao = 88n;
			expect(handler_0x44_DIFFICULTY(frame)).toBeNull();
			return frame.stack[0];
		};
		expect(read(Hardfork.LONDON)).toBe(99n);
		expect(read(Hardfork.MERGE)).toBe(88n);
		expect(read()).toBe(88n);
	});
});
