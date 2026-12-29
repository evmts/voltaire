/**
 * Runs the TypeScript examples of a documentation page against the source and
 * compares every `console.log` with the comment beside it. It does not check
 * types or that the build emits the imported files.
 */
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { compileFunction } from "node:vm";
import ts from "typescript";
import { expect } from "vitest";

const root = fileURLToPath(new URL("../", import.meta.url));
const { exports } = JSON.parse(
	readFileSync(join(root, "package.json"), "utf8"),
) as { exports: Record<string, { import?: string } | null | undefined> };

/** Finds the source module behind a public `@tevm/voltaire/*` import. */
const loadPublicModule = async (specifier: string): Promise<unknown> => {
	const key = specifier.replace("@tevm/voltaire", ".");
	const target =
		key in exports || !key.startsWith("./evm/")
			? exports[key]?.import
			: exports["./evm/*"]?.import?.replace("*", key.slice("./evm/".length));
	if (!target) throw new Error(`${specifier} is not a public export`);
	const base = join(root, target.replace("./dist/", "src/")).slice(0, -3);
	const file = [`${base}.ts`, `${base}.js`].find((path) => existsSync(path));
	if (!file) throw new Error(`${specifier} has no source at ${base}`);
	return import(/* @vite-ignore */ file);
};

type Example = { line: number; imports: string; body: string };
type Logged = { line: number; actual: unknown; documented: unknown };

const EXCERPT = /from ['"](?:\.|vitest)|^export |^describe\(/m;
const IMPORT = /^import [^;]*;$/gm;
const LOG = /^([ \t]*)console\.log\((.*)\);(?:[ \t]*\/\/ (.+))?$/gm;

/**
 * Lists the examples of a page. An example may use the imports of an earlier
 * one. The "Implementation" and "Testing" sections can also hold excerpts of
 * the package's own source and tests, which are left out.
 */
export const examplesOf = (page: string): Example[] => {
	const imports = new Set<string>();
	return [
		...page.matchAll(/```(?:typescript|ts|javascript|js)\n([\s\S]*?)```/g),
	]
		.filter(
			({ 1: code = "", index }) =>
				!EXCERPT.test(code) ||
				!/^(?:Implementation|Testing)$/.test(
					page.slice(0, index).split(/^## /m).at(-1)?.split("\n")[0] ?? "",
				),
		)
		.map(({ 1: code = "", index }) => {
			for (const [statement] of code.matchAll(IMPORT)) imports.add(statement);
			return {
				line: page.slice(0, index).split("\n").length + 1,
				imports: [...imports].join("\n"),
				// Keeps the line count, so that reported lines match the page.
				body: code.replace(IMPORT, (found) => found.replace(/[^\n]/g, "")),
			};
		});
};

const compile = (source: string) =>
	ts.transpileModule(source, {
		reportDiagnostics: true,
		compilerOptions: {
			module: ts.ModuleKind.CommonJS,
			target: ts.ScriptTarget.ES2022,
		},
	});

const isExpression = (text: string) =>
	compile(`(${text})`).diagnostics?.length === 0;

/**
 * `[8n] (42 % 17)` and `[8n] - wrapped` document the value `[8n]`. The
 * explanation is not checked.
 */
const readings = (comment: string) => {
	const value = comment.replace(/\s+\((?:[^()]|\([^()]*\))*\)$/, "");
	const texts = [comment, value, value.replace(/\s+- .*$/, "")];
	return [...new Set(texts)].filter(isExpression);
};

/**
 * Runs an example and passes each logged value with its documented value to
 * `check`. It calls `check` at once because later code can change the value.
 */
const runExample = async (
	{ line, imports, body }: Example,
	check: (logged: Logged) => void,
): Promise<void> => {
	const modules = new Map<string, unknown>();
	for (const [, specifier = ""] of imports.matchAll(/from ['"]([^'"]+)['"]/g))
		modules.set(specifier, await loadPublicModule(specifier));

	// Comments are evaluated in place because they may use the example's names.
	const checked = body.replace(
		LOG,
		(_, indent, args, comment = "", offset: number) => {
			const at = line + body.slice(0, offset).split("\n").length - 1;
			const documented = readings(comment).map((text) => `() => [${text}]`);
			return `${indent}$log(${at}, [${documented}], [${args}]);`;
		},
	);
	const { outputText, diagnostics = [] } = compile(
		`${imports}\n{\n${checked}\n}`,
	);
	const [invalid] = diagnostics;
	if (invalid)
		throw new Error(
			`line ${line}: ${ts.flattenDiagnosticMessageText(invalid.messageText, " ")}`,
		);

	const log = (at: number, documented: (() => unknown)[], actual: unknown) => {
		for (const read of documented) {
			let value: unknown;
			try {
				value = read();
			} catch {
				// Prose can parse as code: `MAX (copied)` is a call. Try without it.
				continue;
			}
			check({ line: at, actual, documented: value });
			return;
		}
		throw new Error(`line ${at}: the comment does not document a value`);
	};
	compileFunction(outputText, ["require", "exports", "$log", "console"])(
		(specifier: string) => modules.get(specifier),
		{},
		log,
		// LOG did not match this call, so nothing would check it.
		{ log: () => expect.unreachable("write the call on one line, with `;`") },
	);
};

/** Every example must log something, and each value must match its comment. */
export const expectExamplesToRun = async (page: string): Promise<void> => {
	const examples = examplesOf(page);
	expect(examples.length, "examples on the page").toBeGreaterThan(0);
	for (const example of examples) {
		// Count only the calls the runner instruments, ignoring literal text.
		const logCount = example.body.match(LOG)?.length ?? 0;
		expect(logCount, `logs at line ${example.line}`).toBeGreaterThan(0);
		const checked = new Set<number>();
		await runExample(example, ({ line, actual, documented }) => {
			expect(actual, `line ${line}`).toStrictEqual(documented);
			checked.add(line);
		});
		expect(checked.size, `logs checked at line ${example.line}`).toBe(logCount);
	}
};
