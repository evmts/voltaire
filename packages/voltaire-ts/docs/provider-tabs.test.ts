import { readFileSync } from "node:fs";
import { expect, it } from "vitest";

const page = readFileSync(new URL("./index.mdx", import.meta.url), "utf8");
const styles = readFileSync(new URL("./style.css", import.meta.url), "utf8");

it("keeps provider names whole and the selected underline on its own row", () => {
	expect(page).toMatch(/role="tablist"[^>]*className="voltaire-provider-tabs"/);
	expect(styles).toMatch(/\.voltaire-provider-tabs\s*\{[^}]*flex-wrap:\s*wrap/);
	expect(styles).toMatch(
		/\.voltaire-provider-tabs \[role="tab"\]\s*\{[^}]*white-space:\s*nowrap/,
	);
	expect(styles).toContain('.voltaire-provider-tabs [aria-selected="true"]::after');
	expect(page).not.toContain("tab-indicator");
});

it("connects every installation tab to a distinct existing detail panel", () => {
	const panels = [...page.matchAll(/role="tab"[^>]*aria-controls="([^"]+)"/g)];
	expect(panels).toHaveLength(5);
	expect(new Set(panels.map((match) => match[1])).size).toBe(panels.length);
	for (const [, id] of panels) {
		expect(page).toContain(`id="${id}"`);
	}
});
