/**
 * Runs the RLP overview sample published on the introduction and home pages.
 * The code is read from the .mdx source, so the page and the test cannot drift.
 */
import { readFileSync } from "node:fs";
import ts from "typescript";
import { describe, expect, it, vi } from "vitest";

const modules: Record<string, () => Promise<Record<string, unknown>>> = {
	"@tevm/voltaire": () => import("../src/index.js"),
	"@tevm/voltaire/Abi": () => import("../src/primitives/Abi/index.js"),
	"@tevm/voltaire/Hex": () => import("../src/primitives/Hex/index.js"),
	"@tevm/voltaire/Keccak256": () => import("../src/crypto/Keccak256/index.js"),
	"@tevm/voltaire/Rlp": () => import("../src/primitives/Rlp/index.js"),
};

function readSample(page: string): string {
	const mdx = readFileSync(new URL(page, import.meta.url), "utf8");
	const samples = [...mdx.matchAll(/^```typescript\n([\s\S]*?)^```/gm)]
		.map((m) => m[1] as string)
		.filter((code) => code.includes("Rlp.encode("));
	expect(samples).toHaveLength(1);
	return samples[0] as string;
}

/** Runs a sample as CommonJS and returns the named top-level constants. */
async function run(
	code: string,
	names: string[],
	log: (...args: unknown[]) => void,
): Promise<Record<string, unknown>> {
	const loaded: Record<string, unknown> = {};
	for (const [, id] of code.matchAll(/from '([^']+)'/g)) {
		const load = modules[id as string];
		if (!load) throw new Error(`Unmapped docs import: ${id}`);
		loaded[id as string] = await load();
	}
	const js = ts.transpile(code, {
		module: ts.ModuleKind.CommonJS,
		target: ts.ScriptTarget.ES2022,
	});
	const body = `${js}\nreturn { ${names.join(", ")} };`;
	return new Function("require", "exports", "console", body)(
		(id: string) => loaded[id],
		{},
		{ log },
	);
}

// RLP list of the 20-byte address and the single byte 42
const encoded = "d694742d35cc6634c0532925a3b844bc9e7595f51e3e2a";
// transfer(0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045, 1e18)
const calldata = `a9059cbb${"d8da6bf26964af9d7eed9e03e53415d37aa96045".padStart(64, "0")}${(10n ** 18n).toString(16).padStart(64, "0")}`;
const checksum = "0x742d35CC6634c0532925a3B844bc9e7595f51E3e";
const toHex = (bytes: unknown) =>
	Buffer.from(bytes as Uint8Array).toString("hex");

describe("Entry page samples", () => {
	it("introduction.mdx runs and its commented outputs are correct", async () => {
		const code = readSample("./introduction.mdx");
		const out = await run(
			`${code}
const checksum = Address.toChecksummed(addr);
const ether = Wei.toEther(value);
const gwei = Wei.toGwei(value);`,
			["encoded", "selector", "calldata", "checksum", "ether", "gwei"],
			vi.fn(),
		);
		expect(toHex(out.encoded)).toBe(encoded);
		expect(toHex(out.selector)).toBe("a9059cbb");
		expect(toHex(out.calldata)).toBe(calldata);
		expect(out.checksum).toBe(checksum);
		expect(out.ether).toBe("1");
		expect(out.gwei).toBe(1_000_000_000n);
		expect(code).toContain(`Address.toChecksummed(addr);   // "${checksum}"`);
		expect(code).toContain('Wei.toEther(value);   // "1"');
	});

	it("index.mdx runs and its commented outputs are correct", async () => {
		const code = readSample("./index.mdx");
		const log = vi.fn();
		const out = await run(code, ["encoded", "selector", "calldata"], log);
		expect(toHex(out.encoded)).toBe(encoded);
		expect(toHex(out.selector)).toBe("a9059cbb");
		expect(toHex(out.calldata)).toBe(calldata);
		expect(log.mock.calls).toEqual([[checksum], ["1"]]);
		expect(code).toContain(`Address.toChecksummed(addr)) // "${checksum}"`);
	});
});
