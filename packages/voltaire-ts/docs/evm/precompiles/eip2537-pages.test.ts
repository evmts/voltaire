/**
 * Reads the published EIP-2537 pages and checks them against the source:
 * addresses, gas formulas, input and output sizes, and every example's output.
 */
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { inspect } from "node:util";
import { compileFunction } from "node:vm";
import ts from "typescript";
import { describe, expect, it } from "vitest";
import {
	execute,
	PrecompileAddress,
} from "../../../src/evm/precompiles/precompiles.js";
import * as Gas from "../../../src/primitives/GasConstants/Precompile.js";
import { PRAGUE } from "../../../src/primitives/Hardfork/index.js";

const root = fileURLToPath(new URL("../../../", import.meta.url));
const read = (path: string) => readFileSync(join(root, "docs", path), "utf8");

type Spec = {
	key: keyof typeof PrecompileAddress;
	/** Input bytes, or input bytes per pair when `batched`. */
	input: number;
	output: number;
	batched?: true;
	gas: (pairs: bigint) => bigint;
	discounts?: readonly bigint[];
};

const specs: Record<string, Spec> = {
	"bls12-g1-add": {
		key: "BLS12_G1_ADD",
		input: 256,
		output: 128,
		gas: () => Gas.Bls12G1Add,
	},
	"bls12-g1-msm": {
		key: "BLS12_G1_MSM",
		input: 160,
		output: 128,
		batched: true,
		gas: Gas.calculateBls12G1MsmCost,
		discounts: Gas.Bls12G1MsmDiscountTable,
	},
	"bls12-g2-add": {
		key: "BLS12_G2_ADD",
		input: 512,
		output: 256,
		gas: () => Gas.Bls12G2Add,
	},
	"bls12-g2-msm": {
		key: "BLS12_G2_MSM",
		input: 288,
		output: 256,
		batched: true,
		gas: Gas.calculateBls12G2MsmCost,
		discounts: Gas.Bls12G2MsmDiscountTable,
	},
	"bls12-pairing": {
		key: "BLS12_PAIRING",
		input: 384,
		output: 32,
		batched: true,
		gas: Gas.calculateBls12PairingCost,
	},
	"bls12-map-fp-to-g1": {
		key: "BLS12_MAP_FP_TO_G1",
		input: 64,
		output: 128,
		gas: () => Gas.Bls12MapFpToG1,
	},
	"bls12-map-fp2-to-g2": {
		key: "BLS12_MAP_FP2_TO_G2",
		input: 128,
		output: 256,
		gas: () => Gas.Bls12MapFp2ToG2,
	},
};

const discountFor = ({ discounts }: Spec, pairs: bigint): bigint => {
	if (!discounts) throw new Error("this precompile has no discount");
	return discounts[Math.min(Number(pairs), discounts.length) - 1] as bigint;
};

/** Evaluates a documented formula such as `k * 12000 * discount(k) / 1000`. */
const evaluateGas = (formula: string, spec: Spec, pairs: bigint): bigint =>
	compileFunction(`return ${formula.replace(/\b\d+\b/g, "$&n")}`, [
		"k",
		"discount",
	])(pairs, (k: bigint) => discountFor(spec, k));

const expectGasFormula = (formula: string, spec: Spec) => {
	for (const pairs of [1n, 2n, 7n, 128n, 129n]) {
		expect(evaluateGas(formula, spec, pairs), `${pairs} pairs`).toBe(
			spec.gas(pairs),
		);
	}
};

const field = (page: string, name: string) => {
	const value = page.match(new RegExp(`^\\*\\*${name}:\\*\\* (.+)$`, "m"))?.[1];
	if (!value) throw new Error(`the page has no ${name} line`);
	return value.replaceAll("`", "");
};

/** Table rows as trimmed cells, without backticks or link targets. */
const tableRows = (page: string) =>
	[...page.matchAll(/^\|(.+)\|$/gm)].map(([, row]) =>
		(row as string).split("|").map((cell) =>
			cell
				.trim()
				.replace(/\[([^\]]+)\]\([^)]+\)/g, "$1")
				.replaceAll("`", ""),
		),
	);

/** Finds the source module behind a public `@tevm/voltaire/*` import. */
const loadPublicModule = async (specifier: string) => {
	const { exports } = JSON.parse(
		readFileSync(join(root, "package.json"), "utf8"),
	);
	const target = exports[specifier.replace("@tevm/voltaire", ".")]?.import;
	if (!target) throw new Error(`${specifier} is not a public export`);
	const base = join(root, target.replace("./dist/", "src/")).slice(0, -3);
	const file = [`${base}.ts`, `${base}.js`].find((path) => existsSync(path));
	if (!file) throw new Error(`${specifier} has no source at ${base}`);
	return import(/* @vite-ignore */ file);
};

/** Runs an example and returns what it logged and what its comments promise. */
const runExample = async (source: string) => {
	const modules = new Map<string, unknown>();
	for (const [, specifier] of source.matchAll(/from '([^']+)'/g)) {
		modules.set(
			specifier as string,
			await loadPublicModule(specifier as string),
		);
	}
	const { outputText } = ts.transpileModule(source, {
		compilerOptions: {
			module: ts.ModuleKind.CommonJS,
			target: ts.ScriptTarget.ES2022,
		},
	});
	const logged: string[] = [];
	compileFunction(outputText, ["require", "exports", "console"])(
		(specifier: string) => modules.get(specifier),
		{},
		{ log: (value: unknown) => logged.push(inspect(value)) },
	);
	const promised = [
		...source.matchAll(/^console\.log\(.*\); \/\/ (.+)$/gm),
	].map(([, value]) => value);
	return { logged, promised };
};

const examples = (page: string) =>
	[...page.matchAll(/```(?:typescript|ts|javascript|js)\n([\s\S]+?)```/g)].map(
		([, code]) => code as string,
	);

describe.each(Object.entries(specs))("%s page", (slug, spec) => {
	const page = read(`evm/precompiles/${slug}.mdx`);

	it("gives the address the EVM uses", () => {
		expect(field(page, "Address")).toBe(PrecompileAddress[spec.key]);
		expect(page).toContain(
			`title: "0x${Number(PrecompileAddress[spec.key]).toString(16).padStart(2, "0")} `,
		);
	});

	it("gives the gas formula the EVM charges", () => {
		expectGasFormula(field(page, "Gas"), spec);
	});

	it("gives byte ranges that cover the input", () => {
		const ranges = tableRows(page)
			.map(([bytes]) => bytes?.match(/^(\d+)–(\d+)$/))
			.filter((range) => range != null)
			.map(([, start, end]) => [Number(start), Number(end)] as const);
		let next = 0;
		for (const [start, end] of ranges) {
			expect(start).toBe(next);
			next = end + 1;
		}
		expect(next).toBe(spec.input);
		expect(page).toContain(
			spec.batched ? `${spec.input}-byte pairs` : `exactly ${spec.input} bytes`,
		);
		expect(page).toMatch(
			new RegExp(`output is (?:one )?${spec.output}[- ]bytes?`),
		);
	});

	it("runs its examples and logs what the comments say", async () => {
		const sources = examples(page);
		expect(sources.length).toBeGreaterThan(0);
		for (const source of sources) {
			const { logged, promised } = await runExample(source);
			expect(promised.length).toBeGreaterThan(0);
			expect(logged).toEqual(promised);
		}
	});

	if (spec.discounts) {
		it("lists the discounts and costs the EVM uses", () => {
			const rows = tableRows(page).filter(([pairs]) =>
				/^\d+$/.test(pairs ?? ""),
			);
			expect(rows.length).toBeGreaterThan(0);
			for (const [pairs, discount, gas] of rows) {
				const k = BigInt(pairs as string);
				expect(BigInt(discount as string)).toBe(discountFor(spec, k));
				expect(BigInt((gas as string).replaceAll(",", ""))).toBe(spec.gas(k));
			}
		});
	}
});

describe("EIP-2537 overview", () => {
	const page = read("evm/precompiles/bls12-381/index.mdx");
	const rows = tableRows(page).filter(([address]) => /^0x/.test(address ?? ""));

	it("lists the seven precompiles in address order", () => {
		expect(rows.map(([address, key]) => [Number(address), key])).toEqual(
			Object.values(specs)
				.map(({ key }) => [Number(PrecompileAddress[key]), key])
				.sort(([a], [b]) => Number(a) - Number(b)),
		);
	});

	it.each(Object.values(specs))("describes $key", (spec) => {
		const row = rows.find(([, key]) => key === spec.key) ?? [];
		const [, , gas, input, output] = row as string[];
		expectGasFormula(gas as string, spec);
		expect(input).toBe(
			spec.batched ? `${spec.input} × k bytes` : `${spec.input} bytes`,
		);
		expect(output).toBe(`${spec.output} bytes`);
	});

	it("runs its examples and logs what the comments say", async () => {
		for (const source of examples(page)) {
			const { logged, promised } = await runExample(source);
			expect(logged).toEqual(promised);
		}
		expect(examples(page)).toHaveLength(1);
	});
});

it.each(["voltaire-ts", "voltaire-zig"])(
	"%s llms.txt links each precompile page under its address",
	(pkg) => {
		const index = readFileSync(join(root, "..", pkg, "docs/llms.txt"), "utf8");
		const links = [
			...index.matchAll(/\((0x\w+)\)\]\(([^)]*\/bls12-[\w-]+)\)/g),
		].map(([, address, path]) => [path, Number(address)]);
		expect(links).toEqual(
			Object.entries(specs).map(([slug, { key }]) => [
				`/evm/precompiles/${slug}`,
				Number(PrecompileAddress[key]),
			]),
		);
	},
);

describe("documented sizes", () => {
	it.each(Object.values(specs))(
		"$key accepts only its documented size",
		(spec) => {
			const address = PrecompileAddress[spec.key];
			// All zeros is a valid input: points at infinity, or the zero element.
			const result = execute(
				address,
				new Uint8Array(spec.input),
				200_000n,
				PRAGUE,
			);
			expect(result.success).toBe(true);
			expect(result.gasUsed).toBe(spec.gas(1n));
			expect(result.output).toHaveLength(spec.output);

			for (const size of [0, spec.input - 1, spec.input + 1]) {
				const rejected = execute(
					address,
					new Uint8Array(size),
					200_000n,
					PRAGUE,
				);
				expect(rejected.success, `${size} bytes`).toBe(false);
				expect(rejected.gasUsed).toBe(200_000n);
			}
		},
	);
});

it("applies the subgroup rule in the overview's validation table", () => {
	// (0, 2) is on the curve y² = x³ + 4 but has order 3.
	const lowOrder = new Uint8Array(128);
	lowOrder[127] = 2;
	const accepts = (key: Spec["key"], size: number) => {
		const input = new Uint8Array(size);
		input.set(lowOrder);
		return execute(PrecompileAddress[key], input, 200_000n, PRAGUE).success;
	};
	const row = tableRows(read("evm/precompiles/bls12-381/index.mdx")).find(
		([check]) => check === "Points in the prime-order subgroup",
	);
	const [, add, batch] = row as string[];
	expect(add).toBe(accepts("BLS12_G1_ADD", 256) ? "No" : "Yes");
	expect(batch).toBe(accepts("BLS12_G1_MSM", 160) ? "No" : "Yes");
	expect(batch).toBe(accepts("BLS12_PAIRING", 384) ? "No" : "Yes");
	expect([add, batch]).toEqual(["No", "Yes"]);
});

describe("developer reference", () => {
	const rows = tableRows(read("dev/precompiles-reference.mdx"));

	it.each(Object.values(specs))("lists $key", (spec) => {
		const address = `0x${Number(PrecompileAddress[spec.key]).toString(16).padStart(2, "0").toUpperCase()}`;
		expect(rows.filter(([, name]) => name === spec.key)).toEqual([
			[address, spec.key, "Prague", expect.any(String)],
		]);
		const [, input, output, gas] =
			rows.find(([name]) => name === spec.key) ?? [];
		expect(input).toBe(
			spec.batched ? `k * ${spec.input} bytes` : `${spec.input} bytes`,
		);
		expect(output).toMatch(new RegExp(`^${spec.output} bytes`));
		expectGasFormula(gas as string, spec);
	});
});

it("no page describes the draft EIP-2537 layout", () => {
	// Drafts had separate G1 and G2 multiplication and ran from 0x0b to 0x13.
	const names = /BLS12_G[12]_?MUL|bls12-g[12]-mul/;
	const range = /0x(?:0b|01)`?(?:-|\.\.| to )`?0x13/i;
	const generated = /^(?:ghosts|generated-api)\//;
	const stale = readdirSync(join(root, "docs"), {
		recursive: true,
		encoding: "utf8",
	}).filter((path) => {
		if (!path.endsWith(".mdx") || generated.test(path)) return false;
		const page = read(path);
		return names.test(page) || range.test(page);
	});
	// The overview warns readers about the old layout.
	expect(stale).toEqual(["evm/precompiles/bls12-381/index.mdx"]);
});
