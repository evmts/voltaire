import { describe, expect, it } from "vitest";
import { from as createFrame } from "../Frame/from.js";
import { handle as lt } from "./0x10_LT.js";
import { handle as gt } from "./0x11_GT.js";
import { handle as slt } from "./0x12_SLT.js";
import { handle as sgt } from "./0x13_SGT.js";

const MINUS_ONE = (1n << 256n) - 1n;

/**
 * The top of the stack is the left operand: `PUSH1 2 PUSH1 1 LT` is `1 < 2`.
 * This matches the Zig handlers and SUB, DIV and MOD in this package.
 */
describe("comparison operand order", () => {
	it.each([
		["LT", lt, 1n, 2n, 1n],
		["LT", lt, 2n, 1n, 0n],
		["GT", gt, 2n, 1n, 1n],
		["GT", gt, 1n, 2n, 0n],
		["SLT", slt, MINUS_ONE, 1n, 1n],
		["SLT", slt, 1n, MINUS_ONE, 0n],
		["SGT", sgt, 1n, MINUS_ONE, 1n],
		["SGT", sgt, MINUS_ONE, 1n, 0n],
	] as const)("%s", (_name, handler, top, second, expected) => {
		const frame = createFrame({ gas: 100n });
		frame.stack.push(second, top);
		expect(handler(frame)).toBeNull();
		expect(frame.stack).toEqual([expected]);
	});
});
