/**
 * voltaire-effect is no longer built in this repository, so nothing else
 * notices when a page imports an entry point that npm does not serve.
 * See docs/VOLTAIRE_EFFECT_MIGRATION.md.
 */
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

const docs = dirname(fileURLToPath(import.meta.url));

/** Entry points of voltaire-effect@1.0.1 that load. `./jsonrpc` is declared but was not packed. */
const PUBLISHED = new Set([
	"voltaire-effect",
	"voltaire-effect/primitives",
	"voltaire-effect/crypto",
	"voltaire-effect/services",
	"voltaire-effect/native",
]);

/** Text that a page must carry when it shows the unreleased 2.x API. */
const NOTICE =
	"https://github.com/evmts/voltaire/blob/main/docs/VOLTAIRE_EFFECT_MIGRATION.md";

const pages = readdirSync(docs, { recursive: true, encoding: "utf8" })
	.filter((file) => /\.mdx?$/.test(file) && !/^ghosts[\\/]tests/.test(file))
	.map((file) => ({ file, text: readFileSync(join(docs, file), "utf8") }));

function effectImports(text: string): string[] {
	return [
		...text.matchAll(/(?:from|import)\s*\(?\s*["'](voltaire-effect[^"']*)["']/g),
	].map((match) => match[1] as string);
}

function brokenImports(text: string): string[] {
	const warned =
		text.includes(NOTICE) &&
		text.includes("voltaire-effect 2.x, which is not published to npm");
	return effectImports(text).filter(
		(specifier) =>
			!PUBLISHED.has(specifier) &&
			!(warned && specifier === "voltaire-effect/transport"),
	);
}

describe("voltaire-effect in docs", () => {
	it("requires an explicit warning for the unpublished transport module", () => {
		const transport = 'import { request } from "voltaire-effect/transport"';
		const link = `[migration](${NOTICE})`;
		const warning = "voltaire-effect 2.x, which is not published to npm";
		expect(brokenImports([transport, link].join("\n"))).toEqual([
			"voltaire-effect/transport",
		]);
		expect(brokenImports([transport, warning, link].join("\n"))).toEqual([]);
	});

	it("rejects unknown imports even on pages with a migration notice", () => {
		const page = [
			"voltaire-effect 2.x, which is not published to npm",
			`[migration](${NOTICE})`,
			'import "voltaire-effect/bogus"',
		].join("\n");
		expect(brokenImports(page)).toEqual(["voltaire-effect/bogus"]);
	});

	it("imports only published entry points or clearly labeled 2.x transport", () => {
		const importing = pages.filter(({ text }) => effectImports(text).length > 0);
		expect(importing.length).toBeGreaterThan(0);
		const broken = importing.flatMap(({ file, text }) =>
			brokenImports(text).map((specifier) => `${file}: ${specifier}`),
		);
		expect(broken).toEqual([]);
	});

	it("uses the package's real npm name", () => {
		const misnamed = pages
			.filter(({ text }) => text.includes("@tevm/voltaire-effect"))
			.map(({ file }) => file);
		expect(misnamed).toEqual([]);
	});
});
