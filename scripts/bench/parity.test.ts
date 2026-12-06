import { describe, expect, test } from "bun:test";
import { hash as keccakTs } from "../../packages/voltaire-ts/src/crypto/Keccak256/hash.js";
import * as canon from "./canon.ts";
import { loadEnv } from "./env.ts";
import { culpritsOf, formatMismatches, parityPassed, runParity } from "./parity.ts";
import { type AnyWorkload, defineWorkload, type Impl, isAvailable } from "./types.ts";
import { buildWorkloads } from "./workloads/index.ts";

type B = Uint8Array;
const corpus = Array.from({ length: 64 }, (_, i) => Uint8Array.of(i, i * 7, 255 - i));
const good = (name: string): Impl<B> => ({ key: "ts", name, run: (x: B) => keccakTs(x), canon: canon.bytes });

/** Correct everywhere except input #`at`, where one output bit is flipped. */
function flipped(name: string, at: number, byte = 17, bit = 3): Impl<B> {
	return {
		key: "viem",
		name,
		run: (x: B) => {
			const out = Uint8Array.from(keccakTs(x));
			if (x === corpus[at]) out[byte] ^= 1 << bit;
			return out;
		},
		canon: canon.bytes,
	};
}

const wl = (impls: AnyWorkload["impls"], c: readonly unknown[] = corpus): AnyWorkload =>
	defineWorkload({ id: "synthetic", title: "t", category: "c", unit: "u", description: "d", corpus: c, bench: [c], impls });

describe("parity gate", () => {
	test("all-agreeing implementations pass and are counted", async () => {
		const r = await runParity([wl([good("A"), good("B"), { ...good("C"), run: (x: unknown) => canon.toHex(keccakTs(x as B)) }] as never)]);
		expect(parityPassed(r)).toBe(true);
		expect(r).toMatchObject({ workloads: 1, implementations: 3, vectorsCompared: 64, outputsCompared: 192, mismatches: 0 });
	});

	test("a single flipped bit in one output fails the gate and names the culprit, input and byte", async () => {
		const r = await runParity([wl([good("A"), flipped("Wrong", 41), good("C")] as never)]);
		expect(parityPassed(r)).toBe(false);
		expect(r.mismatches).toBe(1);
		const m = r.details[0];
		expect(m).toMatchObject({ workload: "synthetic", index: 41, culprits: ["Wrong"] });
		expect(m.groups.map((g) => g.impls)).toEqual([["A", "C"], ["Wrong"]]);
		const ref = canon.toHex(keccakTs(corpus[41]));
		expect(m.groups[0].output).toBe(ref);
		const text = formatMismatches(r);
		expect(text).toContain("MISMATCH workload=synthetic input#41 culprit(s)=Wrong");
		expect(text).toContain("(first diff @ byte 17)");
		expect(text).toContain(ref);
	});

	test("a throw in only some implementations is a mismatch; a throw in all is agreement", async () => {
		const throwsAt = (name: string, at: number): Impl<B> => ({
			...good(name),
			run: (x: B) => {
				if (x === corpus[at]) throw new RangeError("boom");
				return keccakTs(x);
			},
		});
		const some = await runParity([wl([good("A"), good("B"), throwsAt("T", 9)] as never)]);
		expect(some.mismatches).toBe(1);
		expect(some.details[0].culprits).toEqual(["T"]);
		expect(some.details[0].groups[1].output).toBe("threw: RangeError: boom");
		const all = await runParity([wl([throwsAt("X", 9), throwsAt("Y", 9)] as never)]);
		expect(all.mismatches).toBe(0);
		expect(parityPassed(all)).toBe(true);
	});

	test("canonicalization errors count as a thrown outcome (missing output is never silently equal)", async () => {
		const undef: Impl<B> = { ...good("U"), run: (x: B) => (x === corpus[3] ? undefined : keccakTs(x)) };
		const r = await runParity([wl([good("A"), good("B"), undef] as never)]);
		expect(r.mismatches).toBe(1);
		expect(r.details[0].culprits).toEqual(["U"]);
		expect(r.details[0].groups[1].output).toContain("canon.bytes: unsupported output type undefined");
	});

	test("two-way disagreement with no majority blames both", () => {
		expect(culpritsOf([{ impls: ["A"], output: "0x00" }, { impls: ["B"], output: "0x01" }])).toEqual(["A", "B"]);
	});

	test("async implementations are awaited", async () => {
		const asyncGood: Impl<B> = { ...good("Async"), run: async (x: B) => keccakTs(x) };
		const r = await runParity([wl([good("A"), asyncGood] as never)]);
		expect(parityPassed(r)).toBe(true);
	});

	test("fewer than two available implementations is a failure, unavailable ones are listed", async () => {
		const r = await runParity([wl([good("A"), { key: "native", name: "N", unavailable: "not built" }] as never)]);
		expect(parityPassed(r)).toBe(false);
		expect(r.failures[0]).toContain("parity unprovable");
		expect(r.skipped).toEqual([{ workload: "synthetic", impl: "N", key: "native", reason: "not built" }]);
	});

	test("--require turns an unavailable implementation (or an unknown key) into a failure", async () => {
		const w = wl([good("A"), good("B"), { key: "native", name: "N", unavailable: "not built" }] as never);
		expect(parityPassed(await runParity([w]))).toBe(true);
		const req = await runParity([w], ["native"]);
		expect(req.failures).toEqual(["--require=native: N unavailable (not built)"]);
		const unknown = await runParity([w], ["wasm"]);
		expect(unknown.failures[0]).toContain("--require=wasm: no workload");
	});
});

describe("parity gate on the real suite", () => {
	test("keccak256-32b (Pure TS vs committed primitives.wasm) passes, and one injected flipped bit fails it", async () => {
		const env = await loadEnv(["ts", "wasm"]);
		const [w] = buildWorkloads(env, { exact: "keccak256-32b" });
		expect(w.impls.filter(isAvailable).map((s) => s.key)).toEqual(["ts", "wasm"]);
		expect(w.corpus.length).toBeGreaterThanOrEqual(64);
		expect(parityPassed(await runParity([w]))).toBe(true);
		const victim = w.corpus[50] as B;
		const evil: Impl<unknown> = {
			key: "viem",
			name: "Evil",
			run: (x) => {
				const out = Uint8Array.from(keccakTs(x as B));
				if (x === victim) out[31] ^= 0x80;
				return out;
			},
			canon: canon.bytes,
		};
		const r = await runParity([{ ...w, impls: [...w.impls, evil] }]);
		expect(r.mismatches).toBe(1);
		expect(r.details[0]).toMatchObject({ workload: "keccak256-32b", index: 50, culprits: ["Evil"] });
		expect(formatMismatches(r)).toContain("(first diff @ byte 31)");
	});
});

describe("canonicalization", () => {
	test("utf8 keeps case (EIP-55), bytes ignores hex digit case only", () => {
		expect(canon.toHex(canon.utf8("0xAb"))).not.toBe(canon.toHex(canon.utf8("0xab")));
		expect(canon.bytes("0xAB")).toEqual(canon.bytes("0xab"));
	});

	test("bytes rejects odd-length, non-hex and unprefixed strings", () => {
		expect(() => canon.bytes("0x123")).toThrow();
		expect(() => canon.bytes("0xzz")).toThrow();
		expect(() => canon.bytes("abcd")).toThrow();
		expect(() => canon.bytes(42)).toThrow();
	});

	test("concat is length-prefixed so field boundaries cannot alias", () => {
		const a = canon.concat(Uint8Array.of(1), Uint8Array.of(2, 3));
		const b = canon.concat(Uint8Array.of(1, 2), Uint8Array.of(3));
		expect(canon.toHex(a)).not.toBe(canon.toHex(b));
	});

	test("tree distinguishes empty list from empty string and preserves nesting", () => {
		const forms = [[], new Uint8Array(0), [[]], [new Uint8Array(0)], "0x"].map((x) => canon.toHex(canon.tree(x)));
		expect(forms[1]).toBe(forms[4]); // Uint8Array(0) and "0x" are the same byte string
		expect(new Set([forms[0], forms[1], forms[2], forms[3]]).size).toBe(4);
	});

	test("u256 is 32-byte big-endian and range-checked", () => {
		expect(canon.toHex(canon.u256(1n))).toBe(`0x${"00".repeat(31)}01`);
		expect(canon.u256("0x0100")).toEqual(canon.u256(256));
		expect(() => canon.u256(-1n)).toThrow();
		expect(() => canon.u256(1n << 256n)).toThrow();
	});
});
