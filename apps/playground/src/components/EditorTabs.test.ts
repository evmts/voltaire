import { beforeEach, expect, it } from "vitest";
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
