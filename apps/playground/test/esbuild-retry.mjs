import assert from "node:assert/strict";
import test from "node:test";

test("a failed preload can be retried and concurrent runs share the retry", async (t) => {
	let calls = 0;
	t.mock.module("esbuild-wasm", {
		namedExports: {
			async initialize() {
				if (++calls === 1) throw new Error("simulated download failure");
			},
		},
	});
	const { initEsbuild, isEsbuildReady } = await import("../src/runtime/EsbuildService.ts");
	await assert.rejects(initEsbuild(), /simulated download failure/);
	assert.equal(isEsbuildReady(), false);
	await Promise.all([initEsbuild(), initEsbuild()]);
	assert.equal(isEsbuildReady(), true);
	await initEsbuild();
	assert.equal(calls, 2);
});
