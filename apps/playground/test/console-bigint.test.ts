import { expect, it } from "bun:test";

Object.assign(globalThis, {
	localStorage: { getItem: () => null, setItem: () => {} },
	document: {
		createElement: () => ({
			innerHTML: "",
			set textContent(text: string) {
				this.innerHTML = text;
			},
		}),
	},
});
const { Console } = await import("../src/components/Console.ts");

it("prints objects that contain bigints", () => {
	const container = { parentElement: null, innerHTML: "" };
	const restore = new Console(
		container as unknown as HTMLElement,
	).captureConsole();
	try {
		console.log({ value: 1n });
	} finally {
		restore();
	}
	expect(container.innerHTML).toContain('"value": "1n"');
});
