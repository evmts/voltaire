/** Minimal in-memory stand-in for the Monaco APIs used by the playground */
export function createFakeMonaco() {
	const createModel = (initial: string) => {
		let value = initial;
		const listeners: Array<() => void> = [];
		return {
			getValue: () => value,
			setValue: (next: string) => {
				value = next;
				for (const listener of listeners) listener();
			},
			onDidChangeContent: (listener: () => void) => {
				listeners.push(listener);
			},
			dispose: () => {},
		};
	};

	let activeModel: ReturnType<typeof createModel> | null = null;
	const editor = {
		readOnly: false,
		updateOptions(options: { readOnly: boolean }) {
			this.readOnly = options.readOnly;
		},
		setModel: (model: typeof activeModel) => {
			activeModel = model;
		},
		getModel: () => activeModel,
		getValue: () => activeModel?.getValue() ?? "",
		setValue: (value: string) => activeModel?.setValue(value),
		getPosition: () => null,
		onDidChangeCursorPosition: () => ({ dispose: () => {} }),
	};
	const monaco = {
		Uri: { parse: (value: string) => value },
		editor: { createModel },
	};
	return { editor, monaco };
}
