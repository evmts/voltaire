import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import { examplesOf, expectExamplesToRun } from "../../run-example.js";

const root = fileURLToPath(new URL("./", import.meta.url));

const pages = readdirSync(root, { recursive: true, encoding: "utf8" })
	.filter((path) => path.endsWith(".mdx"))
	.sort()
	.map((path) => ({ path, page: readFileSync(join(root, path), "utf8") }));

describe("opcode pages", () => {
	it.each(pages.filter(({ page }) => examplesOf(page).length > 0))(
		"$path logs what its comments say",
		({ page }) => expectExamplesToRun(page),
	);

	it("gives every page a runnable example", () => {
		const without = pages
			.filter(({ page }) => examplesOf(page).length === 0)
			.map(({ path }) => path);
		expect(pages).not.toEqual([]);
		expect(without).toEqual([]);
	});
});
