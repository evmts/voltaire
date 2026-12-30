/**
 * Runs the TypeScript quick start in the repository README against src/.
 *
 * The example must produce the values its comments show, and calldata with the
 * documented selector, recipient and amount.
 */
import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { expect, it } from "vitest";

const packageRoot = join(dirname(fileURLToPath(import.meta.url)), "..");
const readme = readFileSync(join(packageRoot, "../../README.md"), "utf8");
const pkg = JSON.parse(readFileSync(join(packageRoot, "package.json"), "utf8"));

/** Loads the source module behind a package specifier, read from package.json exports. */
function load(specifier: string): Promise<unknown> {
	const target = pkg.exports[specifier.replace("@tevm/voltaire", ".")]?.import;
	expect(target, `package.json exports ${specifier}`).toBeTypeOf("string");
	const source = join(packageRoot, target.replace(/^\.\/dist\//, "src/"));
	const typescript = source.replace(/\.js$/, ".ts");
	return import(
		pathToFileURL(existsSync(typescript) ? typescript : source).href
	);
}

it("the README quick start produces the values it documents", async () => {
	const example = readme.match(
		/^## Quick Start \(TypeScript\)$[\s\S]*?^```typescript\n([\s\S]*?)^```$/m,
	)?.[1];
	const documented: string[] = [];
	const body = (example ?? "")
		.replace(
			/^import \{([^}]+)\} from '([^']+)';$/gm,
			"const {$1} = await load('$2');",
		)
		.replace(/^(.+); \/\/ "(.*)"$/gm, (_line, expression, value) => {
			documented.push(value);
			return `actual.push(${expression});`;
		})
		.replace(" as const", "");
	expect(documented).toHaveLength(2);

	const actual: string[] = [];
	const AsyncFunction = (async () => {}).constructor as new (
		...parameters: string[]
	) => (...values: unknown[]) => Promise<{
		selector: Uint8Array;
		calldata: Uint8Array | string;
	}>;
	const { selector, calldata } = await new AsyncFunction(
		"load",
		"actual",
		`${body}\nreturn { selector, calldata };`,
	)(load, actual);
	expect(actual).toEqual(documented);

	const hex = (value: Uint8Array | string) =>
		typeof value === "string"
			? value
			: `0x${Buffer.from(value).toString("hex")}`;
	const recipient = "d8da6bf26964af9d7eed9e03e53415d37aa96045";
	const amount = (10n ** 18n).toString(16);
	expect(hex(selector)).toBe("0xa9059cbb");
	expect(hex(calldata)).toBe(
		`0xa9059cbb${recipient.padStart(64, "0")}${amount.padStart(64, "0")}`,
	);
});
