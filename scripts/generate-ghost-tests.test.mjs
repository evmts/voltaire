import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";

const ts = "packages/voltaire-ts";
const zig = "packages/voltaire-zig";
const output = `${ts}/docs/ghosts/tests`;
const script = "generate-ghost-tests.mjs";

// Exercise the real CLI against a disposable local workspace, with no remotes.
function workspace(t) {
	const root = fs.mkdtempSync(path.join(import.meta.dirname, ".ghost-tests-"));
	t.after(() => fs.rmSync(root, { recursive: true, force: true }));
	execFileSync("jj", ["--no-pager", "git", "init", "--no-colocate", root], {
		stdio: "pipe",
	});
	const target = path.join(root, "scripts", script);
	fs.mkdirSync(path.dirname(target));
	fs.copyFileSync(path.join(import.meta.dirname, script), target);
	fs.mkdirSync(path.join(root, ts), { recursive: true });
	function write(file, content) {
		const input = path.join(root, file);
		fs.mkdirSync(path.dirname(input), { recursive: true });
		fs.writeFileSync(input, content);
	}
	function run(status, args, cwd = root) {
		const result = spawnSync(process.execPath, [target, ...args], {
			cwd, encoding: "utf8",
		});
		const text = result.stdout + result.stderr;
		assert.equal(result.status, status, text);
		return text;
	}
	return { root, write, run, read: p => fs.readFileSync(path.join(root, p), "utf8") };
}

test("one output root, unique package paths, exact attribution and idempotent writes", t => {
	const { root, write, run, read } = workspace(t);
	const files = [
		[`${ts}/src/a.test.ts`, "typescript/src/a.test.ts.mdx", "typescript", "first\n"],
		[`${zig}/src/a.test.ts`, `typescript/${zig}/src/a.test.ts.mdx`, "typescript", "second"],
		[`${zig}/examples/b.spec.jsx`, "typescript/examples/b.spec.jsx.mdx", "javascript", "third"],
		["tests/a b.test.tsx", "typescript/tests/a b.test.tsx.mdx", "typescript", "fourth"],
		["swift/Tests/A.swift", "swift/Tests/A.swift.mdx", "swift", "fifth"],
	];
	for (const [file, , , body] of files) write(file, body);
	const paths = files.map(([file]) => file);
	assert.match(run(1, []), /5 differences/);
	assert.equal(fs.existsSync(path.join(root, output)), false);
	assert.match(run(0, ["--write", ...paths], path.join(root, ts)), /Updated 5/);
	for (const [file, page, lang, body] of files) {
		const result = read(`${output}/${page}`);
		assert.ok(result.includes(`source: '${file}'\n`));
		assert.ok(result.includes(`description: 'Test examples from ${file}'`));
		assert.ok(result.endsWith(`\n\n\`\`\`${lang}\n${body}\n\`\`\`\n`));
	}
	assert.equal(fs.existsSync(path.join(root, "docs")), false);
	assert.match(run(0, ["--check"]), /0 differences, 0 unmatched/);
	assert.match(run(0, ["--write", ...paths]), /Updated 0/);
	write(paths[0], "updated");
	assert.match(run(1, ["--check", paths[0]]), /changed /);
	assert.ok(read(`${output}/${files[0][1]}`).includes("first"));
});

test("named Zig tests preserve nested blocks, quoted braces, comments and embedded fences", t => {
	const { write, run, read } = workspace(t);
	const file = `${zig}/src/list.zig.md`;
	const block = [
		'test "braces {" {',
		'    const close = "}"; // }',
		"    const open = '{';",
		"    {",
		"        // ```",
		"    }",
		"}",
	].join("\n");
	write(file, `outside\n${block}\noutside\ntest "second" {}\n`);
	run(0, ["--write", file]);
	const result = read(`${output}/zig/src/list.zig.md.mdx`);
	assert.ok(result.includes(`### braces {\n\n\`\`\`\`zig\n${block}\n\`\`\`\`\n`));
	assert.ok(result.includes('### second\n\n```zig\ntest "second" {}\n```\n'));
	assert.ok(!result.includes("outside"));
	run(0, ["--check"]);
});

test("invalid or incomplete input fails before publishing any selected page", t => {
	const { write, run, read } = workspace(t);
	const file = `${ts}/src/one.test.js`;
	const page = `${output}/typescript/src/one.test.js.mdx`;
	const other = `${zig}/src/two.zig`;
	write(file, "previous");
	run(0, ["--write", file]);
	const previous = read(page);
	write(file, "replacement");
	for (const [invalid, reason] of [
		['test "unfinished" {\n', /Unclosed Zig test/],
		['test "broken"\n', /Malformed Zig test/],
		['test "first" {\ntest "second" {}', /Malformed Zig test/],
		['test "empty" {}\ntest "open" {', /Unclosed Zig test/],
		['test "literal" {\n    const s = ";\n}', /Unclosed literal/],
		["\n", /Invalid or empty source/],
		[Buffer.from([0xff]), /Invalid UTF-8/],
	]) {
		write(other, invalid);
		assert.match(run(1, ["--check"]), reason);
		assert.match(run(1, ["--write", file, other]), reason);
		assert.equal(read(page), previous);
	}
	write(other, "// no tests");
	assert.match(run(1, ["--write", other]), /No named Zig tests/);
	assert.match(run(1, ["--write", file, "missing.test.ts"]), /tracked test source/);
	assert.match(run(1, ["--write"]), /Usage/);
	assert.equal(read(page), previous);
});

test("legacy test pages migrate explicitly and unrelated or unmatched pages survive", t => {
	const { write, run, read } = workspace(t);
	const file = `${zig}/examples/demo.test.ts`;
	const page = `${output}/typescript/examples/demo.test.ts.mdx`;
	const archive = `${output}/swift/Tests/Old.swift.mdx`;
	write(file, "old");
	write(page, [
		"---",
		"title: '[TS/JS] examples/demo.test.ts'",
		"source: 'examples/demo.test.ts'",
		"---", "",
		"> Auto-generated from test file: examples/demo.test.ts", "",
		"```typescript", "old", "```", "",
	].join("\n"));
	write(archive, "historical content");
	assert.match(run(1, ["--check", file]), /metadata /);
	run(0, ["--write", file]);
	run(0, ["--check", file]);
	assert.match(run(1, ["--check"]), /0 differences, 1 unmatched/);
	assert.equal(read(archive), "historical content");
	const annotated = read(page) + "human annotation\n";
	write(page, annotated);
	assert.match(run(1, ["--write", file]), /unrecognized page/);
	assert.equal(read(page), annotated);
	write(page, "manual edits");
	assert.match(run(1, ["--write", file]), /unrecognized page/);
	assert.equal(read(page), "manual edits");
});

test("conflicting output paths and symlink destinations cannot receive writes", t => {
	const { root, write, run } = workspace(t);
	const file = "tests/a.test.ts";
	write(file, "root");
	write(`${ts}/${file}`, "package");
	assert.match(run(1, ["--write", file]), /Output collision/);
	fs.unlinkSync(path.join(root, ts, file));
	const outside = path.join(root, "other");
	fs.mkdirSync(outside);
	fs.mkdirSync(path.join(root, output), { recursive: true });
	fs.symlinkSync(outside, path.join(root, output, "typescript"), "dir");
	assert.match(run(1, ["--write", file]), /Symlink in output/);
	assert.deepEqual(fs.readdirSync(outside), []);
});
