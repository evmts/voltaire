import { describe, expect, it } from "vitest";
import { sub } from "../arithmetic/index.js";
import { Frame } from "../Frame/index.js";
import { handler_0x7F_PUSH32 as PUSH32 } from "../stack/handlers/index.js";
import { GT, LT, SGT, SLT } from "./index.js";

const minusOne = (1n << 256n) - 1n;

/** Runs `PUSH32 second PUSH32 top OP`, as compiled code does for `op(top, second)`. */
function run(op: typeof LT, top: bigint, second: bigint): bigint | undefined {
	const word = (value: bigint) => {
		const hex = value.toString(16).padStart(64, "0");
		return Uint8Array.from(hex.match(/../g) ?? [], (byte) =>
			Number.parseInt(byte, 16),
		);
	};
	const frame = Frame({
		bytecode: Uint8Array.from([0x7f, ...word(second), 0x7f, ...word(top)]),
		gas: 1000n,
	});
	expect(PUSH32(frame)).toBeNull();
	expect(PUSH32(frame)).toBeNull();
	expect(op(frame)).toBeNull();
	return frame.stack.at(-1);
}

describe("operand order", () => {
	it("takes the first operand from the top of the stack, as SUB does", () => {
		expect(run(sub, 3n, 1n)).toBe(2n);
	});

	it.each([
		{ op: LT, name: "LT", top: 1n, second: 2n },
		{ op: GT, name: "GT", top: 2n, second: 1n },
		{ op: SLT, name: "SLT", top: minusOne, second: 1n },
		{ op: SGT, name: "SGT", top: 1n, second: minusOne },
	])("$name compares the top item with the second", ({ op, second, top }) => {
		expect(run(op, top, second)).toBe(1n);
		expect(run(op, second, top)).toBe(0n);
	});
});
