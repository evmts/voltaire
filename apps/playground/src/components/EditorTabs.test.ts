import { afterEach, beforeEach, expect, it } from "vitest";
import { createFakeMonaco } from "../fakeMonaco.js";
import type { ApiMode } from "./ApiModeToggle.js";
import { EditorTabs } from "./EditorTabs.js";

const toMode = (source: string, mode: ApiMode) =>
	mode === "wasm"
		? source.replace(/from "@tevm\/voltaire"/g, 'from "@tevm/voltaire/wasm"')
		: source;

let tabs: EditorTabs;
let container: HTMLElement;
let fake: ReturnType<typeof createFakeMonaco>;

function open(...names: string[]): void {
	for (const name of names) {
		tabs.openFile({ name, path: name, content: `// ${name}` });
	}
}

beforeEach(() => {
	container = document.createElement("div");
	document.body.append(container);
	fake = createFakeMonaco();
	tabs = new EditorTabs(
		container,
		fake.monaco as never,
		fake.editor as never,
		undefined,
		toMode,
	);
});

it.each([
	{ position: "before", close: 0, active: "B" },
	{ position: "at", close: 1, active: "C" },
	{ position: "after", close: 2, active: "B" },
])("closing a tab $position the active one activates $active", (test) => {
	open("A", "B", "C");
	tabs.switchToTabByIndex(1);
	container
		.querySelectorAll<HTMLElement>(".editor-tab-close")
		[test.close].click();
	expect(tabs.getActiveTab()?.name).toBe(test.active);
});

it("preserves explicit WASM imports in edited code", () => {
	const source =
		'import { Hex } from "@tevm/voltaire";\nimport * as Wasm from "@tevm/voltaire/wasm";';
	tabs.openFile({ name: "A", path: "A", content: source });
	tabs.setApiMode("wasm");
	fake.editor.setValue(`${fake.editor.getValue()}\n// edited`);
	tabs.setApiMode("regular");
	expect(fake.editor.getValue()).toBe(`${source}\n// edited`);
	expect(tabs.getActiveTab()?.isDirty).toBe(true);
});

it("keeps the remaining explicit import when the first import is deleted", () => {
	const explicit = 'import * as Wasm from "@tevm/voltaire/wasm";';
	tabs.openFile({
		name: "A",
		path: "A",
		content: `import { Hex } from "@tevm/voltaire";\n${explicit}`,
	});
	tabs.setApiMode("wasm");
	fake.editor.setValue(explicit);
	tabs.setApiMode("regular");
	expect(fake.editor.getValue()).toBe(explicit);
});

it("preserves an import-only edit when the mode temporarily hides the difference", () => {
	const source = 'import { Hex } from "@tevm/voltaire";';
	tabs.openFile({ name: "A", path: "A", content: source });
	const edit = source.replace("voltaire", "voltaire/wasm");
	fake.editor.setValue(edit);
	tabs.setApiMode("wasm");
	tabs.setApiMode("regular");
	expect(fake.editor.getValue()).toBe(edit);
});

it("allows editing again after leaving a one-way preview", () => {
	open("A");
	tabs.setApiMode("zig");
	expect(fake.editor.readOnly).toBe(true);
	tabs.setApiMode("wasm");
	expect(fake.editor.readOnly).toBe(false);
});

afterEach(() => {
	container.remove();
});

function button(name: string): HTMLButtonElement {
	const match = Array.from(document.querySelectorAll("button")).find(
		(item) => (item.getAttribute("aria-label") ?? item.textContent) === name,
	);
	if (!match) throw new Error(`Could not find button ${name}`);
	return match;
}

function press(key: string): void {
	document.activeElement?.dispatchEvent(
		new KeyboardEvent("keydown", { key, bubbles: true, cancelable: true }),
	);
}

it("identifies file controls and keeps focus when selecting and closing", () => {
	open("A", "B");
	expect(button("B").getAttribute("aria-pressed")).toBe("true");
	expect(button("Close A")).not.toBe(button("Close B"));
	button("A").focus();
	button("A").click();
	expect(document.activeElement).toBe(button("A"));
	expect(button("A").getAttribute("aria-pressed")).toBe("true");
	expect(button("B").getAttribute("aria-pressed")).toBe("false");
	button("Close A").focus();
	button("Close A").click();
	expect(document.activeElement).toBe(button("B"));
});

it("navigates and dismisses file actions, then closes other or all tabs", () => {
	open("A", "B");
	const trigger = button("Actions for A");
	trigger.focus();
	trigger.click();
	expect(trigger.getAttribute("aria-expanded")).toBe("true");
	expect(document.activeElement).toBe(button("Close"));
	press("ArrowUp");
	expect(document.activeElement).toBe(button("Close All"));
	press("Escape");
	expect(document.querySelector('[role="menu"]')).toBeNull();
	expect(document.activeElement).toBe(trigger);
	expect(trigger.getAttribute("aria-expanded")).toBe("false");
	trigger.click();
	press("ArrowDown");
	expect(document.activeElement).toBe(button("Close Others"));
	button("Close Others").click();
	expect(tabs.getAllTabs().map((tab) => tab.name)).toEqual(["A"]);
	expect(document.activeElement).toBe(button("A"));
	button("Actions for A").click();
	expect(button("Close Others").disabled).toBe(true);
	press("ArrowDown");
	expect(document.activeElement).toBe(button("Close All"));
	button("Close All").click();
	expect(tabs.getActiveTab()).toBeNull();
	expect(document.activeElement?.textContent).toBe("No files open");
});
