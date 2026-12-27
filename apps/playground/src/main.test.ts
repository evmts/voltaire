import { afterEach, beforeEach, expect, it, vi } from "vitest";
import html from "../index.html?raw";

const state = vi.hoisted(() => ({
	editor: null as null | {
		getValue(): string;
		setValue(value: string): void;
	},
	execute: vi.fn(),
	addEntry: vi.fn(),
}));

vi.mock("./features/VimMode.js", () => ({
	VimMode: class {
		isEnabled() {
			return false;
		}
	},
}));
vi.mock("./components/Editor.js", async () => {
	const { createFakeMonaco } = await import("./fakeMonaco.js");
	return {
		Editor: class {
			fake = createFakeMonaco();
			constructor() {
				state.editor = this.fake.editor;
			}
			async init() {}
			getMonaco() {
				return this.fake.monaco;
			}
			getEditor() {
				return this.fake.editor;
			}
			getValue() {
				return this.fake.editor.getValue();
			}
			getInlineSuggestions() {
				return null;
			}
			applySettings() {}
			dispose() {}
		},
	};
});
vi.mock("./runtime/Executor.js", () => ({
	Executor: class {
		execute = state.execute;
	},
}));
vi.mock("./features/ExecutionHistory.js", () => ({
	ExecutionHistory: class {
		addEntry = state.addEntry;
	},
}));
vi.mock("./examples/showcase.js", () => ({
	showcaseExamples: {
		"a.ts": 'import { Hex } from "@tevm/voltaire";\nconst a = 1;',
		"b.ts": 'import { Hex } from "@tevm/voltaire";\nconst b = 2;',
	},
}));
vi.mock("./examples/primitives.js", () => ({ primitiveExamples: {} }));
vi.mock("./examples/crypto.js", () => ({ cryptoExamples: {} }));
vi.mock("./examples/evm.js", () => ({ evmExamples: {} }));
vi.mock("./examples/standards.js", () => ({ standardsExamples: {} }));
vi.mock("./examples/recipes.js", () => ({ recipesExamples: {} }));
vi.mock("./examples/contract.js", () => ({ contractExamples: {} }));

const originalConsole = { ...console };

function click(selector: string, index = 0): void {
	document.querySelectorAll<HTMLElement>(selector)[index].click();
}

beforeEach(async () => {
	vi.resetModules();
	state.execute.mockReset();
	state.addEntry.mockReset();
	localStorage.clear();
	window.history.replaceState({}, "", "/");
	window.matchMedia = vi.fn(() => ({ addEventListener: vi.fn() })) as never;
	console.error = vi.fn();
	document.body.innerHTML = new DOMParser().parseFromString(
		html,
		"text/html",
	).body.innerHTML;
	await import("./main.js");
	await vi.waitFor(() =>
		expect(document.querySelector(".api-mode-btn")).not.toBeNull(),
	);
});

afterEach(() => {
	Object.assign(console, originalConsole);
});

it("shows and records failed runs", async () => {
	state.execute.mockResolvedValue({
		success: false,
		error: new Error("boom"),
		duration: 1,
	});
	click("#run-button");
	await vi.waitFor(() => expect(state.addEntry).toHaveBeenCalled());

	expect(document.querySelector(".console-error")?.textContent).toContain(
		"boom",
	);
	expect(state.addEntry.mock.calls[0][0].output).toContain("boom");
});

it("applies the API mode to each tab's own content", () => {
	click('.file-tree-file[data-path="showcase/b.ts"]');
	click(".editor-tab", 0);
	click('[data-mode="wasm"]');

	expect(state.editor?.getValue()).toBe(
		'import { Hex } from "@tevm/voltaire/wasm";\nconst a = 1;',
	);
	click(".editor-tab", 1);
	expect(state.editor?.getValue()).toBe(
		'import { Hex } from "@tevm/voltaire/wasm";\nconst b = 2;',
	);
});

it("keeps edits when the API mode changes", () => {
	const edited = 'import { Hex } from "@tevm/voltaire";\nconst edited = 3;';
	state.editor?.setValue(edited);
	click('[data-mode="wasm"]');
	expect(state.editor?.getValue()).toBe(
		edited.replace("@tevm/voltaire", "@tevm/voltaire/wasm"),
	);
	click('[data-mode="swift"]');
	click('[data-mode="regular"]');
	expect(state.editor?.getValue()).toBe(edited);
});

it("attributes a pending run to its original tab even after all tabs close", async () => {
	let finish!: () => void;
	state.execute.mockImplementation(
		() =>
			new Promise((resolve) => {
				finish = () =>
					resolve({ success: false, error: new Error("late error") });
			}),
	);
	click("#run-button");
	click('.file-tree-file[data-path="showcase/b.ts"]');
	click(".editor-tab-close", 1);
	click(".editor-tab-close");
	finish();
	await vi.waitFor(() => expect(state.addEntry).toHaveBeenCalled());
	expect(state.addEntry.mock.calls[0][0]).toMatchObject({
		filePath: "showcase/a.ts",
		output: "late error",
	});
	expect(
		document.querySelector<HTMLButtonElement>("#run-button")?.disabled,
	).toBe(true);
});
