import { init } from "modern-monaco";
import { afterEach, expect, it, vi } from "vitest";
import { Editor } from "./Editor.js";

vi.mock("modern-monaco", () => ({ init: vi.fn() }));

afterEach(() => {
	vi.unstubAllGlobals();
	vi.unstubAllEnvs();
});

it("starts Monaco with one base-relative type bundle and no eager downloads", async () => {
	vi.stubEnv("BASE_URL", "/playground/");
	const fetch = vi.fn();
	vi.stubGlobal("fetch", fetch);
	const stop = new Error("stop at Monaco initialization");
	vi.mocked(init).mockRejectedValueOnce(stop);
	const editor = new Editor(document.createElement("div"));
	await expect(editor.init()).rejects.toBe(stop);
	expect(fetch).not.toHaveBeenCalled();
	expect(vi.mocked(init).mock.calls[0]?.[0]).toMatchObject({
		lsp: {
			typescript: {
				compilerOptions: {
					types: [
						new URL("/playground/voltaire.d.ts", window.location.href).href,
					],
				},
			},
		},
	});
});
