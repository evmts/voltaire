#!/usr/bin/env node
/** Check all ghost fixtures or refresh an explicit list of repository-relative test sources. */
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "..");
const ts = "packages/voltaire-ts/";
const zig = "packages/voltaire-zig/";
const output = `${ts}docs/ghosts/tests/`;
const utf8 = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });

function trackedFiles() {
	// Ask once, without a shell. Keep whitespace and reject conflicts and symlinks.
	const listing = execFileSync(
		"jj",
		[
			"--no-pager", "file", "list", "-T",
			'if(conflict, "conflict", normal_value.file_type()) ++ "\\0" ++ path ++ "\\0"',
		],
		{ cwd: root, maxBuffer: 32 * 1024 * 1024 },
	);
	const fields = utf8.decode(listing).split("\0");
	if (fields.pop() !== "" || !fields.length || fields.length % 2) {
		throw new Error("Incomplete jj file listing");
	}
	const files = new Map();
	for (let i = 0; i < fields.length; i += 2) {
		files.set(fields[i + 1], fields[i]);
	}
	return files;
}

function format(file) {
	if (/\.(test|spec)\.[tj]sx?$/.test(file)) {
		return {
			dir: "typescript", title: "TS/JS", label: "test file",
			fence: /\.tsx?$/.test(file) ? "typescript" : "javascript",
		};
	}
	if (/^swift\/Tests\/.*\.swift$/.test(file)) {
		return { dir: "swift", title: "Swift", label: "Swift test file", fence: "swift" };
	}
	if (/\.zig(\.md)?$/.test(file)) {
		return { dir: "zig", title: "Zig", label: "Zig tests in", fence: "zig" };
	}
}

function candidates(files) {
	const targets = new Map();
	const sources = new Map();
	for (const [file, type] of files) {
		const language = format(file);
		if (!language || file.startsWith(output)) continue;
		if (type !== "file" || /[\r\n\\]/.test(file)) {
			throw new Error(`Unsupported source (${type}): ${file}`);
		}
		// Keep package-local URLs. Give a colliding Zig mirror its own namespace.
		const local = file.replace(/^packages\/voltaire-(ts|zig)\//, "");
		const mirror = file.startsWith(zig) && files.has(ts + local);
		const relative = mirror ? file : local;
		const name = language.dir === "swift" ? relative.replace(/^swift\//, "") : relative;
		const page = `${output}${language.dir}/${name}.mdx`;
		const key = page.normalize().toLowerCase();
		if (targets.has(key)) {
			throw new Error(`Output collision: ${file} and ${targets.get(key)} -> ${page}`);
		}
		targets.set(key, file);
		sources.set(file, { page, language, local });
	}
	return sources;
}

// A named Zig test ends at its matching brace. Exclude quoted literals,
// line comments and multiline string lines from the structural count.
function zigBlocks(file, source) {
	const lines = source.split(/\r?\n/);
	const blocks = [];
	let depth = 0;
	let start;
	let name;
	for (const [i, line] of lines.entries()) {
		if (/^\s*test\s*"/.test(line)) {
			const match = line.match(/^\s*test\s*"((?:[^"\\]|\\.)+)"\s*\{/);
			if (!match || depth) throw new Error(`Malformed Zig test at ${file}:${i + 1}`);
			start = i;
			name = match[1];
		} else if (!depth || /^\s*\\\\/.test(line)) {
			continue;
		}
		const syntax = line.replace(/"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|\/\/.*$/g, "");
		if (/["']/.test(syntax)) throw new Error(`Unclosed literal at ${file}:${i + 1}`);
		for (let j = 0; j < syntax.length; j++) {
			if (syntax[j] === "{") depth++;
			if (syntax[j] !== "}") continue;
			depth--;
			if (depth !== 0) continue;
			if (syntax.slice(j + 1).trim()) throw new Error(`Trailing text at ${file}:${i + 1}`);
			blocks.push({ name, text: lines.slice(start, i + 1).join("\n") });
			break;
		}
	}
	if (depth) throw new Error(`Unclosed Zig test at ${file}:${start + 1}`);
	return blocks;
}

function header(file, language, legacy = false) {
	const value = file.replaceAll("'", "''");
	return [
		"---",
		`title: '[${language.title}] ${value}'`,
		...(legacy ? [] : [`description: 'Test examples from ${value}'`]),
		`source: '${value}'`,
		"---", "",
		`> Auto-generated from ${language.label}: ${file}`, "", "",
	].join("\n");
}

function readText(file) {
	const bytes = fs.readFileSync(path.join(root, file));
	try {
		return utf8.decode(bytes);
	} catch {
		throw new Error(`Invalid UTF-8: ${file}`);
	}
}

function renderBody(file, language) {
	const source = readText(file);
	if (!source.trim() || source.includes("\0")) {
		throw new Error(`Invalid or empty source: ${file}`);
	}
	const blocks = language.dir === "zig" ? zigBlocks(file, source) : [{ text: source }];
	return blocks.map(({ name, text }) => {
		const heading = name ? `### ${name}\n\n` : "";
		let delimiter = "```";
		for (const [run] of text.matchAll(/`{3,}/g)) {
			if (run.length >= delimiter.length) delimiter = run + "`";
		}
		return `${heading}${delimiter}${language.fence}\n${text}\n${delimiter}\n`;
	}).join("\n");
}

function currentPage(page) {
	// Never follow a symlink through an output directory, including for new pages.
	let target = root;
	for (const part of page.split("/")) {
		target = path.join(target, part);
		const info = fs.lstatSync(target, { throwIfNoEntry: false });
		if (!info) return;
		if (info.isSymbolicLink()) throw new Error(`Symlink in output path: ${page}`);
	}
	return readText(page);
}

function plan(files, selected) {
	const sources = candidates(files);
	const pages = new Set(
		[...files.keys()].filter((p) => p.startsWith(output) && p.endsWith(".mdx")),
	);
	const changes = [];
	let total = 0;
	for (const file of selected.size ? selected : sources.keys()) {
		const item = sources.get(file);
		if (!item) throw new Error(`Expected a tracked test source: ${file}`);
		const { page, language, local } = item;
		const body = renderBody(file, language);
		if (!body && selected.size) throw new Error(`No named Zig tests in ${file}`);
		if (!body) continue;
		total++;
		pages.delete(page);
		const before = currentPage(page);
		const prefix = header(file, language);
		const after = prefix + body;
		if (before === after) continue;
		const legacy = header(local, language, true);
		let status = "missing";
		if (before !== undefined) {
			const recognized = before.startsWith(prefix) || before.startsWith(legacy);
			if (!recognized || !/\n`{3,}\n$/.test(before)) {
				throw new Error(`Refusing to replace unrecognized page: ${page}`);
			}
			status = before === legacy + body ? "metadata" : "changed";
		}
		changes.push({ file, page, before, after, status });
	}
	if (!total) throw new Error("No test sources produced pages");
	return { changes, total, unmatched: selected.size ? [] : [...pages] };
}

function publish(changes) {
	if (!changes.length) return;
	const parent = path.dirname(path.join(root, output));
	fs.mkdirSync(parent, { recursive: true });
	const stage = fs.mkdtempSync(path.join(parent, ".ghost-tests-"));
	try {
		for (const [i, change] of changes.entries()) {
			fs.writeFileSync(path.join(stage, String(i)), change.after);
		}
		for (const [i, { page, before }] of changes.entries()) {
			if (currentPage(page) !== before) throw new Error(`Concurrent edit: ${page}`);
			const target = path.join(root, page);
			fs.mkdirSync(path.dirname(target), { recursive: true });
			fs.renameSync(path.join(stage, String(i)), target);
		}
	} finally {
		fs.rmSync(stage, { recursive: true, force: true });
	}
}

function main([mode = "--check", ...paths]) {
	if (!["--check", "--write"].includes(mode) || (mode === "--write" && !paths.length)) {
		throw new Error("Usage: node scripts/generate-ghost-tests.mjs [--check [source ...] | --write source ...]");
	}
	const { changes, total, unmatched } = plan(trackedFiles(), new Set(paths));
	for (const { status, file, page } of changes) console.log(`${status} ${page} <- ${file}`);
	for (const page of unmatched) console.log(`unmatched ${page}`);
	if (mode === "--write") {
		publish(changes);
		console.log(`Updated ${changes.length} of ${total} selected test pages`);
	} else {
		console.log(`Checked ${total} test pages, ${changes.length} differences, ${unmatched.length} unmatched`);
		if (changes.length || unmatched.length) process.exitCode = 1;
	}
}

try {
	main(process.argv.slice(2));
} catch (error) {
	console.error(error.message);
	process.exitCode = 1;
}
