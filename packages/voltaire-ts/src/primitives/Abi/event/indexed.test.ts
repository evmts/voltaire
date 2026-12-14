import { expect, it } from "vitest";
import * as Hash from "../../Hash/index.js";
import * as Hex from "../../Hex/index.js";
import type { Parameter } from "../Parameter.js";
import { decodeLog, encodeTopics } from "./index.js";

const first = `${"00".repeat(31)}01`;
const second = `${"00".repeat(31)}02`;
const padded = `616263${"00".repeat(29)}`;
const vectors: [Parameter, unknown, string][] = [
	[{ type: "string" }, "abc", "616263"],
	[{ type: "string" }, "", ""],
	[{ type: "bytes" }, "0x616263", "616263"],
	[{ type: "uint256[2]" }, [1n, 2n], first + second],
	[{ type: "uint256[]" }, [1n, 2n], first + second],
	[{ type: "string[]" }, ["abc", "abc"], padded + padded],
	[
		{
			type: "tuple",
			components: [
				{ type: "uint256", name: "x" },
				{ type: "string", name: "y" },
			],
		},
		{ x: 1n, y: "abc" },
		first + padded,
	],
];

for (const [param, value, preimage] of vectors) {
	it(`uses the in-place preimage for indexed ${param.type} (${preimage.length / 2} bytes)`, () => {
		const event = {
			type: "event",
			name: "E",
			anonymous: true,
			inputs: [{ ...param, name: "arg", indexed: true }],
		} as const;
		const expected = Hash.keccak256(Hex.toBytes(`0x${preimage}`));
		expect(encodeTopics(event, { arg: value })).toEqual([expected]);
		expect(decodeLog(event, new Uint8Array(), [expected])).toEqual({
			arg: expected,
		});
	});
}
