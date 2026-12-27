import { afterEach, expect, it, vi } from "vitest";
import { Executor } from "./Executor.js";

const { loadWasm } = vi.hoisted(() => ({ loadWasm: vi.fn() }));
vi.mock("../../../../packages/voltaire-ts/src/wasm-loader/loader.js", () => ({
	loadWasm,
}));
vi.mock("./ModuleRegistry.js", () => ({ moduleRegistry: new Map() }));
vi.mock("./VoltairePlugin.js", () => ({ voltairePlugin: () => ({}) }));
vi.mock("./EsbuildService.js", () => ({
	initEsbuild: vi.fn(),
	esbuild: { build: vi.fn().mockRejectedValue(new Error("stop")) },
}));

afterEach(() => {
	vi.unstubAllEnvs();
});

it("loads the Voltaire WASM from the configured base path", async () => {
	vi.stubEnv("BASE_URL", "/playground/");
	await new Executor().execute("");
	expect(loadWasm).toHaveBeenCalledWith("/playground/wasm/primitives.wasm");
});
