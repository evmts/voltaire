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
import { extcodesize } from "./context/0x3b_EXTCODESIZE.js";
import { extcodecopy } from "./context/0x3c_EXTCODECOPY.js";
import { extcodehash } from "./context/0x3f_EXTCODEHASH.js";
import { balance } from "./context/0x31_BALANCE.js";
import { from } from "./Frame/from.js";
import { createMemoryHost } from "./Host/createMemoryHost.js";
import { sload } from "./storage/handlers/0x54_SLOAD.js";
import { sstore } from "./storage/handlers/0x55_SSTORE.js";
import { create } from "./system/0xf0_CREATE.js";
import { call } from "./system/0xf1_CALL.js";
import { callcode } from "./system/0xf2_CALLCODE.js";
import { delegatecall } from "./system/0xf4_DELEGATECALL.js";
import { create2 } from "./system/0xf5_CREATE2.js";
import { staticcall } from "./system/0xfa_STATICCALL.js";
import { selfdestruct } from "./system/0xff_SELFDESTRUCT.js";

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

	it.each([
		[Hardfork.CONSTANTINOPLE, 2300n, 200n],
		[Hardfork.ISTANBUL, 2300n, null],
		[Hardfork.ISTANBUL, 2301n, 800n],
	] as const)(
		"%s: rewrite a dirty slot with %s gas left",
		(hardfork, gas, cost) => {
			const host = createMemoryHost();
			const frame = from({ address, hardfork, gas: 20000n + gas });
			frame.stack.push(5n, 1n);
			expect(sstore(frame, host)).toBeNull();
			expect(frame.gasRemaining).toBe(gas);

			frame.stack.push(6n, 1n);
			const error = sstore(frame, host);
			if (cost === null) {
				expect(error).toEqual({ type: "OutOfGas" });
				expect(host.getStorage(address, 1n)).toBe(5n);
			} else {
				expect(error).toBeNull();
				expect(frame.gasRemaining).toBe(gas - cost);
				expect(host.getStorage(address, 1n)).toBe(6n);
			}
		},
	);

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

describe("calls and creations", () => {
	const contract = 0x2222n;
	const absent = 0x3333n;
	const delegator = 0x4444n;

	/** A host whose child calls and creations succeed and use no gas. */
	const makeHost = () => {
		const host = createMemoryHost();
		const gasLimits: bigint[] = [];
		const succeed = ({ gasLimit }: { gasLimit: bigint }) => {
			gasLimits.push(gasLimit);
			const output = new Uint8Array(0);
			return { success: true, gasUsed: 0n, output, logs: [], gasRefund: 0n };
		};
		host.setCode(Address.fromNumber(contract), new Uint8Array([0x00]));
		host.setCode(
			Address.fromNumber(delegator),
			new Uint8Array([0xef, 0x01, 0x00, ...Address.fromNumber(contract)]),
		);
		host.setBalance(address, 10n);
		host.call = succeed;
		host.create = (params) => ({ ...succeed(params), address });
		return { host, gasLimits };
	};

	type Handler = (
		frame: ReturnType<typeof frameOn>,
		host: ReturnType<typeof makeHost>["host"],
	) => unknown;

	/** Runs the opcode once per stack (top first) and returns each cost. */
	const costs = (
		handler: Handler,
		hardfork: Hardfork.HardforkType | undefined,
		...stacks: (readonly bigint[])[]
	) => {
		const frame = frameOn(hardfork);
		const { host } = makeHost();
		return stacks.map((stack) => {
			const before = frame.gasRemaining;
			frame.stack.push(...stack.toReversed());
			expect(handler(frame, host)).toBeNull();
			return before - frame.gasRemaining;
		});
	};

	it.each([
		[balance, [contract]],
		[extcodesize, [contract]],
		[extcodecopy, [contract, 0n, 0n, 0n]],
		[extcodehash, [contract]],
	] as const)(
		"%s charges cold then warm access without an explicit fork",
		(handler, stack) => {
			expect(costs(handler, undefined, stack, stack)).toEqual([2600n, 100n]);
		},
	);

	const callStack = (to: bigint, value = 0n) => [0n, to, value, 0n, 0n, 0n, 0n];
	const readStack = (to: bigint) => [0n, to, 0n, 0n, 0n, 0n];

	it.each([
		[Hardfork.HOMESTEAD, 40n, 40n],
		[Hardfork.TANGERINE_WHISTLE, 700n, 700n], // EIP-150
		[Hardfork.CONSTANTINOPLE, 700n, 700n],
		[Hardfork.PETERSBURG, 700n, 700n],
		[Hardfork.ISTANBUL, 700n, 700n],
		[Hardfork.BERLIN, 2600n, 100n], // EIP-2929
		[Hardfork.OSAKA, 2600n, 100n],
		[undefined, 2600n, 100n],
	])("%s: the first call costs %s and the next %s", (hardfork, first, next) => {
		const to = callStack(contract);
		const read = readStack(contract);
		expect(costs(call, hardfork, to, to)).toEqual([first, next]);
		expect(costs(callcode, hardfork, to, to)).toEqual([first, next]);
		expect(costs(delegatecall, hardfork, read, read)).toEqual([first, next]);
		if (hardfork === Hardfork.HOMESTEAD) return;
		if (hardfork === Hardfork.TANGERINE_WHISTLE) return;
		expect(costs(staticcall, hardfork, read, read)).toEqual([first, next]);
	});

	it("charges 25000 more to send value to an empty account", () => {
		// The callee does not use the 2300 stipend, so 9000 - 2300 remains.
		const send = 9000n - 2300n;
		const on = Hardfork.BERLIN;
		expect(costs(call, on, callStack(contract, 1n))).toEqual([2600n + send]);
		expect(costs(call, on, callStack(absent, 1n))).toEqual([
			2600n + send + 25000n,
		]);
		expect(costs(call, on, callStack(absent))).toEqual([2600n]);
		expect(costs(callcode, on, callStack(absent, 1n))).toEqual([2600n + send]);
		// Before EIP-161 the value did not matter.
		expect(costs(call, Hardfork.HOMESTEAD, callStack(absent))).toEqual([
			40n + 25000n,
		]);
	});

	it("charges for the delegate of an EIP-7702 account from Prague", () => {
		const to = callStack(delegator);
		expect(costs(call, Hardfork.CANCUN, to, to)).toEqual([2600n, 100n]);
		expect(costs(call, Hardfork.PRAGUE, to, to)).toEqual([5200n, 200n]);
		expect(costs(call, Hardfork.PRAGUE, callStack(contract), to)).toEqual([
			2600n,
			2700n,
		]);
	});

	it("caps forwarded gas at 63/64 from EIP-150 and fails before it", () => {
		const all = [2n ** 256n - 1n, contract, 0n, 0n, 0n, 0n, 0n].toReversed();
		const { host, gasLimits } = makeHost();
		const frame = frameOn(Hardfork.TANGERINE_WHISTLE);
		frame.stack.push(...all);
		expect(call(frame, host)).toBeNull();
		const left = GAS - 700n;
		expect(gasLimits).toEqual([left - left / 64n]);

		const early = frameOn(Hardfork.HOMESTEAD);
		early.stack.push(...all);
		expect(call(early, host)).toEqual({ type: "OutOfGas" });
		expect(gasLimits).toHaveLength(1);
	});

	it("returns the stipend when the call depth limit stops a call", () => {
		const { host, gasLimits } = makeHost();
		const frame = frameOn(Hardfork.OSAKA);
		frame.callDepth = 1024;
		frame.stack.push(...callStack(contract, 1n).toReversed());
		expect(call(frame, host)).toBeNull();
		expect(GAS - frame.gasRemaining).toBe(2600n + 9000n - 2300n);
		expect(frame.stack).toEqual([0n]);
		expect(gasLimits).toEqual([]);
	});

	it("charges for init code words from Shanghai and limits their number", () => {
		// 33 bytes: two words of memory cost 6 and hashing them costs 12.
		const of = (length: bigint) => [0n, 0n, length, 0n];
		const plain = (length: bigint) => of(length).slice(0, 3);
		expect(costs(create, Hardfork.LONDON, plain(33n))).toEqual([32006n]);
		expect(costs(create, Hardfork.SHANGHAI, plain(33n))).toEqual([32010n]);
		expect(costs(create2, Hardfork.LONDON, of(33n))).toEqual([32018n]);
		expect(costs(create2, Hardfork.SHANGHAI, of(33n))).toEqual([32022n]);

		const attempt = (hardfork: Hardfork.HardforkType, length: bigint) => {
			const frame = frameOn(hardfork);
			frame.stack.push(...plain(length).toReversed());
			return create(frame, makeHost().host);
		};
		expect(attempt(Hardfork.LONDON, 49153n)).toBeNull();
		expect(attempt(Hardfork.SHANGHAI, 49152n)).toBeNull();
		expect(attempt(Hardfork.SHANGHAI, 49153n)).toEqual({ type: "OutOfGas" });
	});

	it("makes a created contract warm", () => {
		const { host } = makeHost();
		const created = 0x5555n;
		host.create = () => ({
			success: true,
			address: Address.fromNumber(created),
			gasUsed: 0n,
			output: new Uint8Array(0),
			logs: [],
			gasRefund: 0n,
		});
		const frame = frameOn(Hardfork.BERLIN);
		frame.stack.push(0n, 0n, 0n);
		expect(create(frame, host)).toBeNull();
		const before = frame.gasRemaining;
		frame.stack.push(...callStack(created).toReversed());
		expect(call(frame, host)).toBeNull();
		expect(before - frame.gasRemaining).toBe(100n);
	});

	it("leaves accounts cold when the opcode runs out of gas", () => {
		const { host } = makeHost();
		const attempt = (handler: Handler, stack: bigint[], gas: bigint) => {
			const frame = from({ address, gas, hardfork: Hardfork.PRAGUE });
			frame.stack.push(...stack.toReversed());
			expect(handler(frame, host)).toEqual({ type: "OutOfGas" });
			return frame.accessedAddresses?.size ?? 0;
		};
		expect(attempt(call, callStack(delegator), 5199n)).toBe(0);
		expect(attempt(selfdestruct, [contract], 7599n)).toBe(0);
	});

	it("charges a delegate that is its own target as warm", () => {
		const { host } = makeHost();
		const self = Address.fromNumber(0x6666n);
		host.setCode(self, new Uint8Array([0xef, 0x01, 0x00, ...self]));
		const frame = frameOn(Hardfork.PRAGUE);
		frame.stack.push(...callStack(0x6666n).toReversed());
		expect(call(frame, host)).toBeNull();
		expect(GAS - frame.gasRemaining).toBe(2700n);
	});

	it("SELFDESTRUCT costs 5000 to a warm account or an empty one with nothing to send", () => {
		const { host } = makeHost();
		const run = (
			to: bigint,
			change?: (frame: ReturnType<typeof frameOn>) => void,
		) => {
			const frame = frameOn(Hardfork.OSAKA);
			change?.(frame);
			frame.stack.push(to);
			const error = selfdestruct(frame, host);
			return { error, cost: GAS - frame.gasRemaining };
		};
		const warm = (frame: ReturnType<typeof frameOn>) => {
			frame.accessedAddresses = new Set([
				Address.toHex(Address.fromNumber(contract)),
			]);
		};
		expect(run(contract, warm)).toEqual({ error: null, cost: 5000n });
		host.setBalance(address, 0n);
		expect(run(absent)).toEqual({ error: null, cost: 7600n });
		expect(
			run(contract, (frame) => {
				frame.isStatic = true;
			}).error,
		).toEqual({ type: "WriteProtection" });
	});

	it.each([
		[Hardfork.HOMESTEAD, 0n, 0n, 24000n],
		[Hardfork.TANGERINE_WHISTLE, 5000n, 30000n, 24000n],
		[Hardfork.ISTANBUL, 5000n, 30000n, 24000n],
		[Hardfork.BERLIN, 7600n, 32600n, 24000n],
		[Hardfork.LONDON, 7600n, 32600n, 0n],
	])(
		"%s: SELFDESTRUCT costs %s, or %s to an empty account, and refunds %s",
		(hardfork, existing, empty, refund) => {
			expect(costs(selfdestruct, hardfork, [contract])).toEqual([existing]);
			expect(costs(selfdestruct, hardfork, [absent])).toEqual([empty]);
			const frame = frameOn(hardfork);
			frame.stack.push(contract);
			expect(selfdestruct(frame, makeHost().host)).toBeNull();
			expect(frame.gasRefunds ?? 0n).toBe(refund);
			expect(frame.stopped).toBe(true);
		},
	);
});
