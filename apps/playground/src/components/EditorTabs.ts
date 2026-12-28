import type * as Monaco from "monaco-editor";
import type { ApiMode } from "./ApiModeToggle.js";
import type { FileNode } from "./FileTree.js";

export interface Tab {
	path: string;
	name: string;
	/** Unedited file as shown in the current API mode */
	content: string;
	/** Unedited file before API mode changes */
	original: string;
	/** User's source before API mode changes */
	source: string;
	isDirty: boolean;
	model: Monaco.editor.ITextModel;
}

type SourceTransform = (source: string, mode: ApiMode) => string;

/** Undo only import lines the mode actually rewrote, even if imports moved. */
function restoreSource(
	source: string,
	edited: string,
	mode: ApiMode,
	transform: SourceTransform,
): string {
	if (mode === "regular") return edited;
	if (mode === "swift" || mode === "zig") return source;

	// Matching by ordinal would change explicit WASM imports after a deletion.
	const originals = new Map<string, string[]>();
	for (const line of source.split("\n")) {
		const shown = transform(line, mode);
		if (shown === line) continue;
		const matches = originals.get(shown) ?? [];
		matches.push(line);
		originals.set(shown, matches);
	}
	return edited
		.split("\n")
		.map((line) => originals.get(line)?.shift() ?? line)
		.join("\n");
}

export class EditorTabs {
	private tabs: Tab[] = [];
	private dismissMenu?: () => void;
	private activeTabIndex = -1;
	private container: HTMLElement;
	private monaco: typeof Monaco;
	private editor: Monaco.editor.IStandaloneCodeEditor;
	private onTabChange?: (tab: Tab | null) => void;
	private transformSource: SourceTransform;
	private apiMode: ApiMode = "regular";

	constructor(
		container: HTMLElement,
		monaco: typeof Monaco,
		editor: Monaco.editor.IStandaloneCodeEditor,
		onTabChange?: (tab: Tab | null) => void,
		transformSource: SourceTransform = (source) => source,
	) {
		this.container = container;
		this.monaco = monaco;
		this.editor = editor;
		this.onTabChange = onTabChange;
		this.transformSource = transformSource;
		this.render();
		this.setupKeyboardShortcuts();
	}

	private setupKeyboardShortcuts(): void {
		document.addEventListener("keydown", (e: KeyboardEvent) => {
			if (e.metaKey || e.ctrlKey) {
				const num = Number.parseInt(e.key, 10);
				if (num >= 1 && num <= 9) {
					e.preventDefault();
					const index = num - 1;
					if (index < this.tabs.length) {
						this.switchToTab(index);
					}
				}
			}
		});
	}

	openFile(file: FileNode): void {
		if (!file.content) return;

		// Check if file already open
		const existingIndex = this.tabs.findIndex((tab) => tab.path === file.path);
		if (existingIndex !== -1) {
			this.switchToTab(existingIndex);
			return;
		}

		// Create Monaco model for this file
		const content = this.transformSource(file.content, this.apiMode);
		const uri = this.monaco.Uri.parse(`file:///${file.path}`);
		const model = this.monaco.editor.createModel(content, "typescript", uri);

		// Listen for content changes
		model.onDidChangeContent(() => {
			const tab = this.tabs.find((t) => t.model === model);
			if (tab) {
				tab.isDirty = model.getValue() !== tab.content;
				this.render();
			}
		});

		// Add new tab
		const newTab: Tab = {
			path: file.path,
			name: file.name,
			content,
			original: file.content,
			source: file.content,
			isDirty: false,
			model,
		};

		this.tabs.push(newTab);
		this.switchToTab(this.tabs.length - 1);
	}

	private switchToTab(index: number): void {
		if (index < 0 || index >= this.tabs.length) return;

		this.activeTabIndex = index;
		const tab = this.tabs[index];

		// Switch Monaco model
		this.editor.setModel(tab.model);

		this.render();

		// Notify listener
		if (this.onTabChange) {
			this.onTabChange(tab);
		}
	}

	private closeTab(index: number): void {

		if (index < 0 || index >= this.tabs.length) return;

		const tab = this.tabs[index];

		// Dispose Monaco model
		tab.model.dispose();

		// Remove tab
		this.tabs.splice(index, 1);

		// Update active tab index
		if (this.tabs.length === 0) {
			this.activeTabIndex = -1;
			this.editor.setModel(null);
			if (this.onTabChange) {
				this.onTabChange(null);
			}
		} else {
			if (index < this.activeTabIndex) {
				// Tabs after the closed one shift left
				this.activeTabIndex--;
			} else if (this.activeTabIndex >= this.tabs.length) {
				this.activeTabIndex = this.tabs.length - 1;
			}
			this.switchToTab(this.activeTabIndex);
			return;
		}

		this.render();
	}

	private closeOtherTabs(keepIndex: number): void {
		const keepTab = this.tabs[keepIndex];

		// Dispose all other models
		for (let i = 0; i < this.tabs.length; i++) {
			if (i !== keepIndex) {
				this.tabs[i].model.dispose();
			}
		}

		// Keep only the specified tab
		this.tabs = [keepTab];
		this.activeTabIndex = 0;
		this.switchToTab(0);
	}

	private closeAllTabs(): void {
		// Dispose all models
		for (const tab of this.tabs) {
			tab.model.dispose();
		}

		this.tabs = [];
		this.activeTabIndex = -1;
		this.editor.setModel(null);

		if (this.onTabChange) {
			this.onTabChange(null);
		}

		this.render();
	}

	private showContextMenu(
		index: number,
		trigger: HTMLButtonElement,
		pointer?: MouseEvent,
	): void {
		this.dismissMenu?.();
		const menu = document.createElement("div");
		menu.className = "tab-context-menu";
		menu.setAttribute("role", "menu");
		menu.setAttribute("aria-label", `Actions for ${this.tabs[index].name}`);
		trigger.setAttribute("aria-expanded", "true");

		const dismiss = () => {
			document.removeEventListener("pointerdown", outside);
			document.removeEventListener("focusin", outside);
			trigger.setAttribute("aria-expanded", "false");
			menu.remove();
			this.dismissMenu = undefined;
		};
		const outside = (event: Event) => {
			if (event.target !== trigger && !menu.contains(event.target as Node))
				dismiss();
		};
		this.dismissMenu = dismiss;
		const options = [
			{ label: "Close", action: () => this.closeTab(index) },
			{
				label: "Close Others",
				action: () => this.closeOtherTabs(index),
				disabled: this.tabs.length === 1,
			},
			{ label: "Close All", action: () => this.closeAllTabs() },
		];
		for (const option of options) {
			const item = document.createElement("button");
			item.type = "button";
			item.className = "tab-context-menu-item";
			item.setAttribute("role", "menuitem");
			item.tabIndex = -1;
			item.disabled = !!option.disabled;
			item.textContent = option.label;
			item.addEventListener("click", () => {
				dismiss();
				trigger.focus();
				option.action();
			});
			menu.appendChild(item);
		}

		document.body.appendChild(menu);
		const rect = trigger.getBoundingClientRect();
		const x = pointer?.clientX || rect.left;
		const y = pointer?.clientY || rect.bottom;
		menu.style.left = `${Math.max(0, Math.min(x, innerWidth - menu.offsetWidth))}px`;
		menu.style.top = `${Math.max(0, Math.min(y, innerHeight - menu.offsetHeight))}px`;

		document.addEventListener("pointerdown", outside);
		document.addEventListener("focusin", outside);
		this.focusMenu(menu, trigger, dismiss);
	}

	private focusMenu(
		menu: HTMLElement,
		trigger: HTMLButtonElement,
		dismiss: () => void,
	): void {
		const items = Array.from(
			menu.querySelectorAll<HTMLButtonElement>("button:enabled"),
		);
		items[0].focus();
		menu.addEventListener("keydown", (event) => {
			const { key } = event;
			if (key === "Escape" || key === "Tab") {
				if (key === "Escape") event.preventDefault();
				dismiss();
				trigger.focus();
				return;
			}
			const current = items.findIndex((item) => item === document.activeElement);
			let next = current;
			if (key === "ArrowDown") next++;
			else if (key === "ArrowUp") next--;
			else if (key === "Home") next = 0;
			else if (key === "End") next = items.length - 1;
			else return;
			event.preventDefault();
			items[(next + items.length) % items.length].focus();
		});
	}

	getActiveTab(): Tab | null {
		return this.activeTabIndex >= 0 ? this.tabs[this.activeTabIndex] : null;
	}

	getAllTabs(): Tab[] {
		return this.tabs;
	}

	/** Show every open tab in the given API mode, keeping user edits */
	setApiMode(mode: ApiMode): void {
		const previousMode = this.apiMode;
		if (mode === previousMode) return;
		this.apiMode = mode;
		// One-way previews cannot be translated back to TypeScript.
		this.editor.updateOptions({ readOnly: mode === "swift" || mode === "zig" });

		for (const tab of this.tabs) {
			const value = tab.model.getValue();
			if (value !== this.transformSource(tab.source, previousMode)) {
				tab.source = restoreSource(
					tab.source,
					value,
					previousMode,
					this.transformSource,
				);
			}

			tab.content = this.transformSource(tab.original, mode);
			const next = this.transformSource(tab.source, mode);
			if (next !== value) tab.model.setValue(next);
			tab.isDirty = tab.source !== tab.original;
		}
		this.render();
	}

	switchToTabByIndex(index: number): void {
		this.switchToTab(index);
	}

	private renderTab(tab: Tab, index: number): HTMLElement {
		const tabEl = document.createElement("div");
		tabEl.className = "editor-tab";
		const active = index === this.activeTabIndex;
		tabEl.classList.toggle("active", active);
		const name = this.tabs.some((other) => other !== tab && other.name === tab.name)
			? tab.path
			: tab.name;

		const label = document.createElement("button");
		label.type = "button";
		label.className = "editor-tab-label";
		label.textContent = tab.name;
		label.setAttribute("aria-label", name);
		label.setAttribute("aria-pressed", String(active));
		if (tab.isDirty) {
			const dot = document.createElement("span");
			dot.className = "editor-tab-dirty";
			dot.textContent = "●";
			label.setAttribute("aria-description", "Unsaved changes");
			label.appendChild(dot);
		}

		const close = document.createElement("button");
		close.type = "button";
		close.className = "editor-tab-close";
		close.textContent = "×";
		close.setAttribute("aria-label", `Close ${name}`);
		close.addEventListener("click", (event) => {
			event.stopPropagation();
			this.closeTab(index);
		});

		const actions = document.createElement("button");
		actions.type = "button";
		actions.className = "editor-tab-actions";
		actions.textContent = "⋯";
		actions.setAttribute("aria-label", `Actions for ${name}`);
		actions.setAttribute("aria-haspopup", "menu");
		actions.setAttribute("aria-expanded", "false");
		actions.addEventListener("click", (event) => {
			event.stopPropagation();
			if (actions.getAttribute("aria-expanded") === "true") this.dismissMenu?.();
			else this.showContextMenu(index, actions);
		});

		tabEl.append(label, close, actions);
		tabEl.addEventListener("click", () => this.switchToTab(index));
		tabEl.addEventListener("contextmenu", (event) => {
			event.preventDefault();
			this.showContextMenu(index, actions, event);
		});
		return tabEl;
	}

	private render(): void {
		const restoreFocus =
			this.container.contains(document.activeElement) || !!this.dismissMenu;
		this.dismissMenu?.();
		this.container.replaceChildren();

		if (this.tabs.length === 0) {
			const empty = document.createElement("div");
			empty.className = "editor-tabs-empty";
			empty.textContent = "No files open";
			empty.tabIndex = -1;
			this.container.appendChild(empty);
			if (restoreFocus) empty.focus();
			return;
		}

		const tabBar = document.createElement("div");
		tabBar.className = "editor-tabs-bar";
		tabBar.setAttribute("role", "group");
		tabBar.setAttribute("aria-label", "Open files");
		this.tabs.forEach((tab, index) => {
			tabBar.appendChild(this.renderTab(tab, index));
		});
		this.container.appendChild(tabBar);
		if (restoreFocus) {
			tabBar.querySelector<HTMLButtonElement>('[aria-pressed="true"]')?.focus();
		}
	}
}
