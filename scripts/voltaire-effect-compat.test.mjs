import assert from "node:assert/strict";
import test from "node:test";
import { checkManifest, importableSubpaths } from "./voltaire-effect-compat.mjs";

const manifest = {
	exports: {
		"./package.json": "./package.json",
		".": { types: "./dist/index.d.ts", import: "./dist/index.js" },
		"./jsonrpc": { import: "./dist/jsonrpc/index.js" },
	},
	dependencies: { "vibelang-runtime": "0.0.16" },
	peerDependencies: { "@tevm/voltaire": ">=0.4.0 <0.8.0", effect: "^4.1.1" },
};
const files = [
	"package.json",
	"dist/index.js",
	"dist/index.d.ts",
	"dist/jsonrpc/index.js",
];
const withPeers = (peers) => ({
	...manifest,
	peerDependencies: { ...manifest.peerDependencies, ...peers },
});

test("accepts ranged peers and complete exports", () => {
	assert.deepEqual(checkManifest(manifest, files), []);
});

test("rejects the exact @tevm/voltaire peer that 1.0.1 shipped", () => {
	assert.deepEqual(checkManifest(withPeers({ "@tevm/voltaire": "0.4.0" }), files), [
		"peerDependencies: @tevm/voltaire is pinned to exactly 0.4.0; use a range",
	]);
});

test("rejects unresolved workspace specs and missing peers", () => {
	assert.deepEqual(
		checkManifest(
			withPeers({ "@tevm/voltaire": "workspace:^", effect: undefined }),
			files,
		),
		[
			'peerDependencies: @tevm/voltaire is still "workspace:^"',
			"peerDependencies: effect is missing",
		],
	);
});

test("rejects an export whose file was not packed, as ./jsonrpc in 1.0.1", () => {
	assert.deepEqual(checkManifest(manifest, files.slice(0, 3)), [
		"exports: ./jsonrpc points at missing ./dist/jsonrpc/index.js",
	]);
});

test("lists importable subpaths", () => {
	assert.deepEqual(importableSubpaths(manifest), [".", "./jsonrpc"]);
	assert.deepEqual(importableSubpaths(manifest, ["./jsonrpc"]), ["."]);
});
