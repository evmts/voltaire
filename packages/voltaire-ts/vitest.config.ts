import { defineConfig } from "vitest/config";

// https://vitest.dev/config/ - for docs
export default defineConfig({
	test: {
		server: {
			deps: {
				external: [/node_modules/],
			},
		},
		pool: "threads",
		testTimeout: 30000,
		hookTimeout: 30000,
		include: [
			"src/**/*.{test,test-d,spec}.{js,mjs,cjs,ts,mts,cts,jsx,tsx}",
			"examples/**/*.test.ts",
			"docs/**/*.test.ts",
			"tests/**/*.test.ts",
		],
		exclude: [
			"node_modules/**",
			"**/node_modules/**",
			"src/mcp-evals/**",
			"tests/mcp-evals/**",
			// Hardware wallet tests require optional peer dependencies (@ledgerhq/*, @trezor/*)
			"src/wallet/hardware/**",
			// Examples import @tevm/voltaire which isn't available during CI validation
			// They also require optional native deps (ffi-napi, ref-napi) for dist/
			"examples/**",
			// Tests that import from examples (which import @tevm/voltaire)
			"src/ethers-provider/**",
			// Auto-generated documentation lib copies have broken imports
			"docs/public/**",
			"docs/zig/**",
		],
		setupFiles: ["./vitest.setup.ts"],
		environment: "node",
		typecheck: {
			enabled: true,
			include: ["**/*.test-d.ts"],
		},
		benchmark: {
			include: ["src/**/*.bench.ts"],
		},
		coverage: {
			reportOnFailure: true,
			include: ["src/**/*.{ts,js,mjs}"],
			// Benchmarks and tests are not library source; exclude them from coverage totals.
			exclude: [
				"src/**/*.d.ts",
				"src/**/*.test.{ts,js,mjs}",
				"src/**/*.test-d.{ts,js,mjs}",
				"src/**/*.spec.{ts,js,mjs}",
				"src/**/*.bench.{ts,js,mjs}",
				"src/**/test-utils.{ts,js}",
			],
			provider: "v8",
			reporter: ["text", "json-summary", "json"],
			thresholds: {
				autoUpdate: false,
				// Floors calibrated across both .ts and .js library source
				lines: 64,
				functions: 59,
				branches: 50,
				statements: 63,
			},
		},
	},
});
