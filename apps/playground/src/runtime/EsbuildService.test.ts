import { afterEach, beforeEach, expect, it, vi } from "vitest";

const initialize = vi.hoisted(() => vi.fn());
vi.mock("esbuild-wasm", () => ({ initialize }));

beforeEach(() => {
	vi.resetModules();
	initialize.mockReset();
});

afterEach(() => {
	vi.unstubAllEnvs();
});

it("retries after a failed load", async () => {
	initialize
		.mockRejectedValueOnce(new Error("offline"))
		.mockResolvedValueOnce(undefined);
	const { initEsbuild, isEsbuildReady } = await import("./EsbuildService.js");

	await expect(initEsbuild()).rejects.toThrow("offline");
	await initEsbuild();
	expect(initialize).toHaveBeenCalledTimes(2);
	expect(isEsbuildReady()).toBe(true);
});

it("loads esbuild from the configured base path", async () => {
	vi.stubEnv("BASE_URL", "/playground/");
	initialize.mockResolvedValue(undefined);
	const { initEsbuild } = await import("./EsbuildService.js");

	await initEsbuild();
	expect(initialize).toHaveBeenCalledWith(
		expect.objectContaining({ wasmURL: "/playground/esbuild.wasm" }),
	);
});
