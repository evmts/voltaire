import { describe, expect, it } from "vitest";
import { Bn254Wasm } from "./bn254.wasm.js";

/**
 * Bn254Wasm is a stub: the Zig BN254 exports are native-only. Every operation
 * must fail loudly instead of returning a wrong point. When an operation is
 * implemented, remove it here and run it against the cases in ./bn254/.
 */
const unimplemented = {
	G1: [
		"add",
		"double",
		"equal",
		"fromAffine",
		"generator",
		"infinity",
		"isOnCurve",
		"isZero",
		"mul",
		"negate",
		"toAffine",
	],
	G2: [
		"add",
		"double",
		"equal",
		"frobenius",
		"fromAffine",
		"generator",
		"infinity",
		"isInSubgroup",
		"isOnCurve",
		"isZero",
		"mul",
		"negate",
		"toAffine",
	],
	Fr: ["add", "inv", "mul"],
	Pairing: ["pair", "pairingCheck"],
};

describe("Bn254Wasm", () => {
	it("exposes exactly the listed operations", () => {
		const actual = Object.fromEntries(
			Object.entries(Bn254Wasm).map(([group, operations]) => [
				group,
				Object.keys(operations).sort(),
			]),
		);
		expect(actual).toEqual(unimplemented);
	});

	it.each(
		Object.entries(Bn254Wasm).flatMap(([group, operations]) =>
			Object.entries(operations).map(
				([name, operation]) =>
					[`${group}.${name}`, operation as () => never] as const,
			),
		),
	)("%s throws not implemented", (_name, operation) => {
		expect(() => operation()).toThrow(
			"Bn254Wasm not yet implemented - requires WASM loader infrastructure",
		);
	});
});
