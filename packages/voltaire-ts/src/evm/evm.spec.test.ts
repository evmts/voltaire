import { describe, expect, it } from "vitest";
import { Address } from "../primitives/Address/index.js";
import {
	BERLIN,
	BYZANTIUM,
	CANCUN,
	CONSTANTINOPLE,
	FRONTIER,
	HOMESTEAD,
	ISTANBUL,
	LONDON,
	PETERSBURG,
	SHANGHAI,
	TANGERINE_WHISTLE,
} from "../primitives/Hardfork/index.js";
import { sdiv } from "./arithmetic/0x05_SDIV.js";
import * as Arithmetic from "./arithmetic/index.js";
import { handle as shl } from "./bitwise/0x1b_SHL.js";
import { handle as shr } from "./bitwise/0x1c_SHR.js";
import { handle as sar } from "./bitwise/0x1d_SAR.js";
import { handle as clz } from "./bitwise/0x1e_CLZ.js";
import * as Comparison from "./comparison/index.js";
import { extcodesize } from "./context/0x3b_EXTCODESIZE.js";
import { extcodecopy } from "./context/0x3c_EXTCODECOPY.js";
import { returndatacopy } from "./context/0x3e_RETURNDATACOPY.js";
import { balance } from "./context/0x31_BALANCE.js";
import { codecopy } from "./context/0x39_CODECOPY.js";
import { handler_0x56_JUMP } from "./control/0x56_JUMP.js";
import { handler_0xf3_RETURN } from "./control/0xf3_RETURN.js";
import { handler_0xfd_REVERT } from "./control/0xfd_REVERT.js";
import { from as createFrame } from "./Frame/from.js";
import { createMemoryHost } from "./Host/createMemoryHost.js";
import { sha3 } from "./keccak/0x20_SHA3.js";
import { handler_0xa0_LOG0 } from "./log/0xa0_LOG0.js";
import { mcopy } from "./memory/0x5e_MCOPY.js";
import { handler_0x5f_PUSH0 } from "./stack/handlers/0x5f_PUSH0.js";
import { handler_0x7F_PUSH32 } from "./stack/handlers/0x7F_PUSH32.js";
import { handler_0x60_PUSH1 } from "./stack/handlers/0x60_PUSH1.js";
import { tload } from "./storage/handlers/0x5c_TLOAD.js";
import { tstore } from "./storage/handlers/0x5d_TSTORE.js";
import { sstore } from "./storage/handlers/0x55_SSTORE.js";
import { create } from "./system/0xf0_CREATE.js";
import { call } from "./system/0xf1_CALL.js";
import { delegatecall } from "./system/0xf4_DELEGATECALL.js";
import { create2 } from "./system/0xf5_CREATE2.js";
import { staticcall } from "./system/0xfa_STATICCALL.js";

const addrA = Address.fromHex("0x1111111111111111111111111111111111111111");
const addrB = Address.fromHex("0x2222222222222222222222222222222222222222");

function makeFrame(overrides: Partial<Parameters<typeof createFrame>[0]> = {}) {
	return createFrame({
		bytecode: new Uint8Array([0x00]),
		gas: 100_000n,
		caller: addrA,
		address: addrA,
		value: 0n,
		calldata: new Uint8Array(0),
		...overrides,
	});
}

describe("EVM execution-spec correctness invariants", () => {
	describe("Operand order (Yellow Paper, appendix H.2)", () => {
		// PUSH1 3, PUSH1 10, OP: the last value pushed is the left operand.
		it.each([
			["SUB", Arithmetic.sub, 7n],
			["DIV", Arithmetic.div, 3n],
			["SDIV", Arithmetic.sdiv, 3n],
			["MOD", Arithmetic.mod, 1n],
			["SMOD", Arithmetic.smod, 1n],
			["EXP", Arithmetic.exp, 1000n],
			["LT", Comparison.LT, 0n],
			["GT", Comparison.GT, 1n],
			["SLT", Comparison.SLT, 0n],
			["SGT", Comparison.SGT, 1n],
		] as const)("10 %s 3", (_name, handler, expected) => {
			const frame = makeFrame({
				bytecode: new Uint8Array([0x60, 3, 0x60, 10]),
			});
			expect(handler_0x60_PUSH1(frame)).toBeNull();
			expect(handler_0x60_PUSH1(frame)).toBeNull();
			expect(handler(frame)).toBeNull();
			expect(frame.stack).toEqual([expected]);
		});

		// Adjacent unsigned words on opposite sides of the signed boundary.
		const maxSigned = new Uint8Array(32).fill(0xff);
		maxSigned[0] = 0x7f;
		const minSigned = new Uint8Array(32);
		minSigned[0] = 0x80;

		it.each([
			["LT", Comparison.LT, 0n, 1n],
			["GT", Comparison.GT, 1n, 0n],
			["SLT", Comparison.SLT, 1n, 0n],
			["SGT", Comparison.SGT, 0n, 1n],
		] as const)(
			"%s distinguishes both PUSH32 orders at the sign bit",
			(_name, compare, minOnTop, maxOnTop) => {
				for (const [second, top, expected] of [
					[maxSigned, minSigned, minOnTop],
					[minSigned, maxSigned, maxOnTop],
				] as const) {
					const frame = makeFrame({
						bytecode: new Uint8Array([0x7f, ...second, 0x7f, ...top]),
					});
					expect(handler_0x7F_PUSH32(frame)).toBeNull();
					expect(handler_0x7F_PUSH32(frame)).toBeNull();
					expect(compare(frame)).toBeNull();
					expect(frame.stack).toEqual([expected]);
				}
			},
		);
	});

	describe("SSTORE (EIP-2200 / EIP-2929 / EIP-3529)", () => {
		it("charges 22100 for cold 0->non-zero, 100 for warm noop, and refunds 4800 on London+ delete", () => {
			const host = createMemoryHost();
			const frame = makeFrame({ gas: 100_000n, hardfork: LONDON });

			// Cold 0 -> 42: 2100 (cold) + 20000 (set) = 22100
			frame.stack.push(42n, 1n);
			expect(sstore(frame, host)).toBeNull();
			expect(frame.gasRemaining).toBe(100_000n - 22_100n);
			expect(host.getStorage(addrA, 1n)).toBe(42n);

			// Warm noop (42 -> 42): 100
			const gasBeforeNoop = frame.gasRemaining;
			frame.stack.push(42n, 1n);
			expect(sstore(frame, host)).toBeNull();
			expect(gasBeforeNoop - frame.gasRemaining).toBe(100n);

			// Simulate new tx where original value is 42 (not 0), then clear 42 -> 0
			const frame2 = makeFrame({ gas: 100_000n, hardfork: LONDON });
			frame2.stack.push(0n, 1n);
			expect(sstore(frame2, host)).toBeNull();
			// Cold (2100) + SstoreReset (2900) = 5000
			expect(frame2.gasRemaining).toBe(100_000n - 5_000n);
			expect(frame2.gasRefunds).toBe(4_800n);
		});

		it("does not mutate storage or warm slot on OutOfGas", () => {
			const host = createMemoryHost();
			const frame = makeFrame({ gas: 5_000n, hardfork: LONDON });
			frame.stack.push(99n, 7n);

			const err = sstore(frame, host);
			expect(err).toEqual({ type: "OutOfGas" });
			expect(host.getStorage(addrA, 7n)).toBe(0n);
			expect(frame.accessedStorageKeys?.size ?? 0).toBe(0);
		});

		it("enforces EIP-2200 2300 gas sentry in Istanbul+", () => {
			const host = createMemoryHost();
			const frame = makeFrame({ gas: 2_300n, hardfork: ISTANBUL });
			frame.stack.push(1n, 1n);
			expect(sstore(frame, host)).toEqual({ type: "OutOfGas" });
		});
	});

	describe("CREATE / CREATE2 & CALL gas, refund, and log accounting", () => {
		it("deducts EIP-150 63/64 gas for CREATE and discards reverted refunds/logs", () => {
			const host = createMemoryHost();
			let seenGasLimit = 0n;
			host.create = (params) => {
				seenGasLimit = params.gasLimit;
				return {
					success: false,
					address: null,
					gasUsed: 10_000n,
					output: new Uint8Array([0xde, 0xad]),
					gasRefund: 4_800n,
					logs: [{ address: addrB, topics: [1n], data: new Uint8Array([1]) }],
				};
			};

			const frame = makeFrame({ gas: 100_000n, hardfork: CANCUN });
			// Stack: [value=0, offset=0, length=0]
			frame.stack.push(0n, 0n, 0n);
			expect(create(frame, host)).toBeNull();

			// Base cost 32000 -> remaining 68000 -> maxGas = 68000 - floor(68000/64) = 66938
			expect(seenGasLimit).toBe(66_938n);
			// Consumed: 32000 + 10000 = 42000
			expect(frame.gasRemaining).toBe(58_000n);
			// Reverted child must NOT leak refunds or logs
			expect(frame.gasRefunds ?? 0n).toBe(0n);
			expect(frame.logs ?? []).toHaveLength(0);
			expect(frame.stack).toEqual([0n]);
		});

		it("discards reverted CALL refunds/logs and propagates successful ones", () => {
			const host = createMemoryHost();
			host.call = () => ({
				success: false,
				gasUsed: 500n,
				output: new Uint8Array([0x01]),
				gasRefund: 4_800n,
				logs: [{ address: addrB, topics: [9n], data: new Uint8Array([2]) }],
			});

			const frame = makeFrame({ gas: 50_000n, hardfork: CANCUN });
			// Stack bottom->top: outLen, outOff, inLen, inOff, value, addr, gas
			frame.stack.push(0n, 0n, 0n, 0n, 0n, 0x2222n, 10_000n);
			expect(call(frame, host)).toBeNull();
			expect(frame.gasRefunds ?? 0n).toBe(0n);
			expect(frame.logs ?? []).toHaveLength(0);
			expect(frame.stack).toEqual([0n]);

			// Now succeed and verify refund + log propagation
			host.call = () => ({
				success: true,
				gasUsed: 500n,
				output: new Uint8Array(0),
				gasRefund: 4_800n,
				logs: [{ address: addrB, topics: [9n], data: new Uint8Array([2]) }],
			});
			const frame2 = makeFrame({ gas: 50_000n, hardfork: CANCUN });
			frame2.stack.push(0n, 0n, 0n, 0n, 0n, 0x2222n, 10_000n);
			expect(call(frame2, host)).toBeNull();
			expect(frame2.gasRefunds).toBe(4_800n);
			expect(frame2.logs).toHaveLength(1);
			expect(frame2.stack).toEqual([1n]);
		});

		it("returns forwarded gas when CALL hits callDepth >= 1024", () => {
			const host = createMemoryHost();
			const frame = makeFrame({
				gas: 10_000n,
				callDepth: 1024,
				hardfork: CANCUN,
			});
			frame.stack.push(0n, 0n, 0n, 0n, 0n, 0x2222n, 5_000n);
			expect(call(frame, host)).toBeNull();
			// Only the 2600 gas cold access is consumed; forwarded gas refunded
			expect(frame.gasRemaining).toBe(7_400n);
			expect(frame.stack).toEqual([0n]);
		});

		it("enforces hardfork gates on CREATE2, DELEGATECALL, STATICCALL", () => {
			const host = createMemoryHost();
			const f1 = makeFrame({ hardfork: BYZANTIUM });
			expect(create2(f1, host)).toEqual({ type: "InvalidOpcode" });

			const f2 = makeFrame({ hardfork: FRONTIER });
			expect(delegatecall(f2, host)).toEqual({ type: "InvalidOpcode" });

			const f3 = makeFrame({ hardfork: HOMESTEAD });
			expect(staticcall(f3, host)).toEqual({ type: "InvalidOpcode" });
		});
	});

	describe("Account access warming & EIP-150 costs", () => {
		it("does not warm address when BALANCE runs out of gas", () => {
			const host = createMemoryHost();
			const frame = makeFrame({ gas: 100n, hardfork: BERLIN });
			frame.stack.push(0x1234n);
			expect(balance(frame, host)).toEqual({ type: "OutOfGas" });
			expect(frame.accessedAddresses?.size ?? 0).toBe(0);
		});

		it("charges EIP-150 700 gas for EXTCODESIZE vs 400 gas for BALANCE in Tangerine Whistle", () => {
			const host = createMemoryHost();
			const fBal = makeFrame({ gas: 1_000n, hardfork: TANGERINE_WHISTLE });
			fBal.stack.push(0x1234n);
			expect(balance(fBal, host)).toBeNull();
			expect(fBal.gasRemaining).toBe(600n);

			const fExt = makeFrame({ gas: 1_000n, hardfork: TANGERINE_WHISTLE });
			fExt.stack.push(0x1234n);
			expect(extcodesize(fExt, host)).toBeNull();
			expect(fExt.gasRemaining).toBe(300n);
		});
	});

	describe("Zero-length memory ops & hardfork/stack-underflow ordering", () => {
		it("does not expand memory on zero-length CODECOPY, EXTCODECOPY, SHA3, RETURN, REVERT, LOG0, MCOPY", () => {
			const host = createMemoryHost();
			const huge = 1n << 250n;

			const fCode = makeFrame({ gas: 1_000n });
			fCode.stack.push(0n, huge, huge);
			expect(codecopy(fCode)).toBeNull();
			expect(fCode.memorySize).toBe(0);

			const fExt = makeFrame({ gas: 5_000n, hardfork: LONDON });
			fExt.stack.push(0n, huge, huge, 0x1234n);
			expect(extcodecopy(fExt, host)).toBeNull();
			expect(fExt.memorySize).toBe(0);

			const fSha = makeFrame({ gas: 1_000n });
			fSha.stack.push(0n, huge);
			expect(sha3(fSha)).toBeNull();
			expect(fSha.memorySize).toBe(0);

			const fRet = makeFrame({ gas: 1_000n });
			fRet.output = new Uint8Array([1, 2, 3]);
			fRet.stack.push(0n, huge);
			expect(handler_0xf3_RETURN(fRet)).toBeNull();
			expect(fRet.output.length).toBe(0);
			expect(fRet.memorySize).toBe(0);

			const fRev = makeFrame({ gas: 1_000n, hardfork: BYZANTIUM });
			fRev.output = new Uint8Array([1, 2, 3]);
			fRev.stack.push(0n, huge);
			expect(handler_0xfd_REVERT(fRev)).toBeNull();
			expect(fRev.output.length).toBe(0);

			const fLog = makeFrame({ gas: 1_000n });
			fLog.stack.push(0n, huge);
			expect(handler_0xa0_LOG0(fLog)).toBeNull();
			expect(fLog.memorySize).toBe(0);

			const fMcopy = makeFrame({ gas: 1_000n, hardfork: CANCUN });
			fMcopy.stack.push(0n, huge, huge);
			expect(mcopy(fMcopy)).toBeNull();
			expect(fMcopy.memorySize).toBe(0);
		});

		it("RETURNDATACOPY enforces EIP-211 offset > returnData.length even when length == 0", () => {
			const f = makeFrame({ gas: 1_000n, hardfork: BYZANTIUM });
			f.returnData = new Uint8Array([1, 2, 3]);
			f.stack.push(0n, 4n, 1n << 200n);
			expect(returndatacopy(f)).toEqual({ type: "OutOfBounds" });

			const fOk = makeFrame({ gas: 1_000n, hardfork: BYZANTIUM });
			fOk.returnData = new Uint8Array([1, 2, 3]);
			fOk.stack.push(0n, 3n, 1n << 200n);
			expect(returndatacopy(fOk)).toBeNull();
			expect(fOk.memorySize).toBe(0);
		});

		it("enforces hardfork gates on PUSH0, TLOAD, TSTORE, MCOPY, REVERT, SHL/SHR/SAR", () => {
			const host = createMemoryHost();
			expect(handler_0x5f_PUSH0(makeFrame({ hardfork: LONDON }))).toEqual({
				type: "InvalidOpcode",
			});
			expect(tload(makeFrame({ hardfork: SHANGHAI }), host)).toEqual({
				type: "InvalidOpcode",
			});
			expect(tstore(makeFrame({ hardfork: SHANGHAI }), host)).toEqual({
				type: "InvalidOpcode",
			});
			expect(mcopy(makeFrame({ hardfork: SHANGHAI }))).toEqual({
				type: "InvalidOpcode",
			});
			expect(handler_0xfd_REVERT(makeFrame({ hardfork: HOMESTEAD }))).toEqual({
				type: "InvalidOpcode",
			});
			expect(shl(makeFrame({ hardfork: BYZANTIUM }))).toEqual({
				type: "InvalidOpcode",
			});
			expect(shr(makeFrame({ hardfork: BYZANTIUM }))).toEqual({
				type: "InvalidOpcode",
			});
			expect(sar(makeFrame({ hardfork: BYZANTIUM }))).toEqual({
				type: "InvalidOpcode",
			});
		});

		it("checks StackUnderflow before OutOfGas on SDIV, SHL, SHR, SAR, CLZ, TLOAD, TSTORE", () => {
			const host = createMemoryHost();
			expect(sdiv(makeFrame({ gas: 0n }))).toEqual({ type: "StackUnderflow" });
			expect(shl(makeFrame({ gas: 0n, hardfork: PETERSBURG }))).toEqual({
				type: "StackUnderflow",
			});
			expect(shr(makeFrame({ gas: 0n, hardfork: CONSTANTINOPLE }))).toEqual({
				type: "StackUnderflow",
			});
			expect(sar(makeFrame({ gas: 0n, hardfork: CONSTANTINOPLE }))).toEqual({
				type: "StackUnderflow",
			});
			expect(clz(makeFrame({ gas: 0n }))).toEqual({ type: "StackUnderflow" });
			expect(tload(makeFrame({ gas: 0n, hardfork: CANCUN }), host)).toEqual({
				type: "StackUnderflow",
			});
			expect(tstore(makeFrame({ gas: 0n, hardfork: CANCUN }), host)).toEqual({
				type: "StackUnderflow",
			});
		});

		it("JUMP rejects 0x5b inside PUSH immediate data using cached JUMPDEST bitset", () => {
			// PUSH1 0x5b, JUMPDEST
			const bytecode = new Uint8Array([0x60, 0x5b, 0x5b]);
			const fBad = makeFrame({ bytecode, gas: 1_000n });
			fBad.stack.push(1n);
			expect(handler_0x56_JUMP(fBad)).toEqual({ type: "InvalidJump" });

			const fGood = makeFrame({ bytecode, gas: 1_000n });
			fGood.stack.push(2n);
			expect(handler_0x56_JUMP(fGood)).toBeNull();
			expect(fGood.pc).toBe(2);
		});
	});
});
