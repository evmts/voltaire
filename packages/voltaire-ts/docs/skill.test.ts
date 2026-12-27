/**
 * Holds docs/skill.md to the source.
 *
 * Mintlify serves docs/skill.md at https://voltaire.tevm.sh/skill.md and at
 * /.well-known/skills/voltaire/skill.md, where `npx skills add https://voltaire.tevm.sh`
 * finds it. A custom skill.md replaces the one Mintlify generates, so nothing
 * else checks it. Every TypeScript block here runs against src/ and must print
 * what its `// =>` comments say.
 */
import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { describe, expect, it } from "vitest";

const docs = dirname(fileURLToPath(import.meta.url));
const packageRoot = join(docs, "..");
const repoRoot = join(packageRoot, "../..");
const skill = readFileSync(join(docs, "skill.md"), "utf8");
const pkg = JSON.parse(readFileSync(join(packageRoot, "package.json"), "utf8"));
const blocks = [...skill.matchAll(/^```ts\n([\s\S]*?)^```$/gm)].map(
	(match) => match[1] ?? "",
);

/** The source module behind a package specifier, read from package.json exports. */
function sourceFor(specifier: string): string {
	const key =
		specifier === "@tevm/voltaire"
			? "."
			: `./${specifier.slice("@tevm/voltaire/".length)}`;
	const target = pkg.exports[key]?.import;
	if (typeof target !== "string") {
		throw new Error(`package.json exports no "${key}"`);
	}
	const base = join(packageRoot, target.replace(/^\.\/dist\//, "src/"));
	for (const candidate of [base.replace(/\.js$/, ".ts"), base]) {
		if (existsSync(candidate)) return candidate;
	}
	throw new Error(`no source file for ${specifier} (${target})`);
}

/** What console.log prints for the values the skill uses. */
const show = (value: unknown): string =>
	typeof value === "bigint" ? `${value}n` : String(value);

/** Runs one block against src/ and returns the lines it logs. */
async function run(block: string): Promise<string[]> {
	const lines: string[] = [];
	const body = block
		.replace(
			/^import \* as (\w+) from "([^"]+)";$/gm,
			'const $1 = await load("$2");',
		)
		.replace(
			/^import \{([^}]+)\} from "([^"]+)";$/gm,
			'const {$1} = await load("$2");',
		)
		// The one TypeScript-only construct in the blocks.
		.replaceAll(" as const", "");
	expect(body).not.toMatch(/^import /m);
	const AsyncFunction = (async () => {}).constructor as new (
		...parameters: string[]
	) => (...values: unknown[]) => Promise<void>;
	await new AsyncFunction("load", "console", body)(
		(specifier: string) => import(pathToFileURL(sourceFor(specifier)).href),
		{ log: (...values: unknown[]) => lines.push(values.map(show).join(" ")) },
	);
	return lines;
}

describe("docs/skill.md", () => {
	it("has the frontmatter Mintlify and the skills CLI require", () => {
		const frontmatter = skill.match(/^---\n([\s\S]*?)\n---\n/)?.[1] ?? "";
		expect(frontmatter).toMatch(/^name: voltaire$/m);
		const description = frontmatter.match(/^description: (.+)$/m)?.[1] ?? "";
		expect(description.length).toBeGreaterThanOrEqual(80);
		expect(description.length).toBeLessThanOrEqual(1024);
	});

	it("has runnable TypeScript blocks", () => {
		expect(blocks.length).toBeGreaterThanOrEqual(2);
	});

	it.each(
		blocks.map((block, index) => [index + 1, block] as const),
	)("block %i prints what its comments say", async (_index, block) => {
		const expected = [...block.matchAll(/\/\/ => (.*)$/gm)].map(
			(match) => match[1],
		);
		expect(expected.length).toBeGreaterThanOrEqual(4);
		expect(await run(block)).toEqual(expected);
	});

	it("names only subpaths that package.json exports", () => {
		const subpaths = [...skill.matchAll(/@tevm\/voltaire\/([A-Za-z0-9]+)/g)].map(
			(match) => match[1],
		);
		expect(subpaths.length).toBeGreaterThanOrEqual(8);
		for (const subpath of subpaths) {
			expect(pkg.exports, `@tevm/voltaire/${subpath}`).toHaveProperty([
				`./${subpath}`,
			]);
		}
	});

	it("keeps the imports the generated skill got wrong out of the docs entry points", async () => {
		const transaction = await import(sourceFor("@tevm/voltaire/Transaction"));
		const utils = await import(sourceFor("@tevm/voltaire/utils"));
		// If these ever become exports, the "Imports that differ" section is stale.
		expect(transaction).not.toHaveProperty("Transaction");
		for (const name of ["retry", "rateLimit", "batch"]) {
			expect(utils).not.toHaveProperty(name);
		}
	});

	it("is linked, with the canonical skills, from the README and the AI page", () => {
		// One install line per canonical skill. `(?=\s)` keeps the first from matching the second.
		const installLines = [
			/^npx skills add evmts\/skills --skill voltaire(?=\s)/m,
			/^npx skills add evmts\/skills --skill voltaire-effect(?=\s)/m,
		];
		const readme = readFileSync(join(repoRoot, "README.md"), "utf8");
		const aiPage = readFileSync(join(docs, "concepts/ai-and-mcp.mdx"), "utf8");
		for (const [name, text] of [
			["skill.md", skill],
			["README.md", readme],
			["concepts/ai-and-mcp.mdx", aiPage],
		] as const) {
			for (const line of installLines) expect(text, name).toMatch(line);
		}
		for (const [name, text] of [
			["README.md", readme],
			["concepts/ai-and-mcp.mdx", aiPage],
		] as const) {
			expect(text, name).toContain("https://voltaire.tevm.sh/skill.md");
		}
	});
});
