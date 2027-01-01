/**
 * Runs the checker on the project's own RLP source, clean and with seeded
 * bugs. Needs Node 22.13+ and no install or build. Leaves its fixtures in the
 * system temp directory.
 */
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
	existsSync,
	mkdirSync,
	mkdtempSync,
	readFileSync,
	writeFileSync,
} from "node:fs";
import { stripTypeScriptTypes } from "node:module";
import { tmpdir } from "node:os";
import path from "node:path";
import { test } from "node:test";
import { fileURLToPath, pathToFileURL } from "node:url";
import { checkLarge, checkModule, corpus, judge } from "./check-rlp.mjs";

const CLI = fileURLToPath(new URL("check-rlp.mjs", import.meta.url));
const SOURCE = path.resolve(CLI, "../../../packages/voltaire-ts/src");
const ENTRY = "primitives/Rlp/index.js";
const IMPORT = /^(?:import|export)\b[^"';]*?from "(\.[^"]+)";/gm;
Error.stackTraceLimit = 0;

// Every module Rlp/index.ts reaches, as JavaScript.
const modules = new Map();
const queue = [ENTRY];
for (const name of queue) {
	if (modules.has(name)) continue;
	const file = path.join(SOURCE, name);
	const code = existsSync(file)
		? readFileSync(file, "utf8")
		: stripTypeScriptTypes(readFileSync(file.replace(/js$/, "ts"), "utf8"));
	modules.set(name, code);
	for (const [, target] of code.matchAll(IMPORT))
		queue.push(path.posix.join(path.posix.dirname(name), target));
}

/** Writes the project's RLP source as a package, after one text edit. */
function build(file = "index", find = "", replace = "") {
	const dir = mkdtempSync(path.join(tmpdir(), "voltaire-rlp-"));
	const edited = `primitives/Rlp/${file}.js`;
	const code = modules.get(edited);
	assert.ok(code?.includes(find), `${file}.js no longer contains: ${find}`);
	const manifest = {
		name: "fixture",
		version: "0.0.0",
		type: "module",
		exports: { "./Rlp": { import: `./${ENTRY}`, require: "./index.cjs" } },
	};
	const files = new Map([
		...modules,
		[edited, code.replaceAll(find, replace)],
		["index.cjs", `module.exports = require("./${ENTRY}");`],
		["package.json", JSON.stringify(manifest)],
	]);
	for (const [name, text] of files) {
		mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
		writeFileSync(path.join(dir, name), text);
	}
	return dir;
}

const load = (...edit) =>
	import(pathToFileURL(path.join(build(...edit), ENTRY)).href);
const names = (result) => result.failures.map((row) => row.name);
const run = (...args) =>
	spawnSync(process.execPath, [CLI, ...args], { encoding: "utf8" });

const PUBLISHED_BUG = ["isCanonical", "depth === 0", "depth === -1"];
/** File, text, replacement, and a function that must be reported. */
const BUGS = [
	[...PUBLISHED_BUG, "isCanonical"],
	["isCanonical", "depth > 31", "depth > 30", "isCanonical"],
	["getRlpItemLength", "length * 256 +", "(length << 8) +", "decode"],
	["getRlpItemLength", "bytes[offset + 1] === 0", "false", "validate"],
	["getRlpItemLength", "length < 56", "length < 55", "decode"],
	["getRlpItemLength", "child, payloadEnd,", "child, end,", "decode stream"],
	["getRlpItemLength", "nextByte < 0x80", "nextByte < 0x7f", "decodeValue"],
	["constants", "MAX_DEPTH = 32", "MAX_DEPTH = 33", "decode"],
	["decode", 'new RlpDecodingError("Cannot', 'new TypeError("Cannot', "decode"],
	["encodeBytes", "len <= 55", "len <= 56", "encode"],
	["encodeList", "totalLength <= 55", "totalLength < 55", "encode branded"],
	[
		"getEncodedLength",
		"totalLength < 56",
		"totalLength <= 56",
		"getEncodedLength",
	],
	[
		"getLength",
		"return 1 + lengthOfLength",
		"return lengthOfLength",
		"getLength",
	],
];

test("the reference agrees with known encodings", () => {
	const known = {
		c88363617483646f67: 9,
		c7c0c1c0c3c0c1c0: 8,
		820400: 3,
		"002f": 1,
	};
	for (const [hex, end] of Object.entries(known))
		assert.equal(
			judge(Uint8Array.from(Buffer.from(hex, "hex")))?.end,
			end,
			hex,
		);
	for (const hex of [
		"",
		"8100",
		"b800",
		"b90000",
		"c281",
		"bfffffffffffffffff",
	])
		assert.equal(judge(Uint8Array.from(Buffer.from(hex, "hex"))), null, hex);
});

test("the project source passes, also after a harmless rewrite", async () => {
	assert.deepEqual(names(checkModule(await load(), corpus(3))), []);
	const rewritten = await load(
		"getRlpItemLength",
		"prefix <= 0x7f",
		"prefix < 0x80",
	);
	assert.deepEqual(names(checkModule(rewritten, corpus(3))), []);
});

for (const [file, find, replace, name] of BUGS) {
	test(`${file}.js: "${replace}" is reported in ${name}`, async () => {
		const found = names(
			checkModule(await load(file, find, replace), corpus(3)),
		);
		assert.ok(found.includes(name), `reported: ${found}`);
	});
}

test("the CLI passes the source and reports the bug published in 0.7.0", () => {
	assert.equal(run("--package", build()).status, 0);
	const { status, stdout } = run("--package", build(...PUBLISHED_BUG));
	assert.equal(status, 1);
	assert.match(
		stdout,
		/isCanonical: \d+ wrong, first .*\[ 0, 0 \]: expected false, got true/,
	);
});

test("the CLI checks the CommonJS file on its own", () => {
	const dir = build();
	writeFileSync(
		path.join(dir, "index.cjs"),
		`module.exports = { ...require("./${ENTRY}"), validate: () => true };`,
	);
	const { status, stdout } = run("--json", "--package", dir);
	assert.equal(status, 1);
	assert.deepEqual(JSON.parse(stdout).map(names), [[], ["validate"]]);
});

test("the CLI exits 2 when it cannot check", () => {
	const dir = build();
	for (const args of [
		["--nope"],
		["--package", path.join(dir, "none")],
		["--package", dir, "--entry", "./Abi"],
	]) {
		const { status, stdout, stderr } = run(...args);
		assert.deepEqual([status, stdout], [2, ""]);
		assert.match(stderr, /^check-rlp: ./);
	}
});

test("a bug that starts at 2^31 bytes needs --large", {
	skip: !process.env.RLP_LARGE && "set RLP_LARGE=1",
}, async () => {
	const bug = await load("encodeBytes", "n = Math.floor(n / 256)", "n >>= 8");
	assert.deepEqual(names(checkModule(bug, corpus(3))), []);
	assert.deepEqual(names(checkLarge(bug)), ["encode", "encode branded"]);
});
