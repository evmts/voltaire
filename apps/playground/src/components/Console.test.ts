import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { Console } from "./Console.js";

const originalConsole = { ...console };
let content: HTMLElement;

beforeEach(() => {
	localStorage.clear();
	console.log = vi.fn();
	document.body.innerHTML =
		'<div id="console"><div id="console-header"></div><div id="console-content"></div></div>';
	content = document.querySelector("#console-content") as HTMLElement;
});

afterEach(() => {
	Object.assign(console, originalConsole);
});

it("prints bigint values inside objects", () => {
	const restore = new Console(content).captureConsole();
	console.log({ value: 1n, nested: [2n] }, 3n);
	restore();
	expect(JSON.parse(content.textContent?.replace(/ 3$/, "") ?? "")).toEqual({
		value: "1n",
		nested: ["2n"],
	});
});

it("applies the saved filter to new entries", () => {
	localStorage.setItem("voltaire-console-filter", "error");
	const output = new Console(content);
	output.log("hidden", "info");
	output.log("shown", "error");
	expect(content.textContent).toBe("shown");
});
