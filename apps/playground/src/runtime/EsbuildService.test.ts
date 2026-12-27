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

it("shares one retry between concurrent callers after a failed load", async () => {
	let finish!: () => void;
	const retry = new Promise<void>((resolve) => {
		finish = resolve;
	});
	initialize
		.mockRejectedValueOnce(new Error("offline"))
		.mockReturnValueOnce(retry);
	const { initEsbuild, isEsbuildReady } = await import("./EsbuildService.js");

	await expect(initEsbuild()).rejects.toThrow("offline");
	const callers = [initEsbuild(), initEsbuild()];
	expect(isEsbuildReady()).toBe(false);
	expect(initialize).toHaveBeenCalledTimes(2);
	finish();
	await Promise.all(callers);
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
