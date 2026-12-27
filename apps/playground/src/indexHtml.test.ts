import { expect, it } from "vitest";
import html from "../index.html?raw";

const page = new DOMParser().parseFromString(html, "text/html");

it("resolves Monaco modules under the configured base path", () => {
	const map = page.querySelector('script[type="importmap"]')?.textContent ?? "";
	const { imports } = JSON.parse(map.replaceAll("%BASE_URL%", "/playground/"));
	for (const [name, url] of Object.entries(imports)) {
		if (name === "typescript") {
			expect(url).toBe("/playground/typescript.js");
			continue;
		}
		expect(url).toMatch(/^\/playground\/node_modules\/modern-monaco\//);
	}
});

it.each([
	"diff-toggle",
	"split-horizontal",
	"split-vertical",
	"sync-scroll",
	"history-button",
	"settings-button",
])("hides the unimplemented %s control", (id) => {
	expect(page.getElementById(id)?.hidden).toBe(true);
});
