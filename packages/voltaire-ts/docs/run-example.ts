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

const EXCERPT = /from ['"](?:\.|vitest)|^export |^describe\(/m;
const IMPORT = /^import [^;]*;$/gm;

/**
 * Lists the examples of a page. An example may use the imports of an earlier
 * one. The "Implementation" and "Testing" sections can also hold excerpts of
 * the package's own source and tests, which are left out.
 */
export const examplesOf = (input: string): Example[] => {
	// Use the same line endings for headings, imports and inline assertions.
	const page = input.replace(/\r\n?/g, "\n");
	const imports = new Set<string>();
	return [
		...page.matchAll(
			/```(?:typescript|ts|javascript|js)(?:[ \t]+[^\n]*)?\n([\s\S]*?)```/g,
		),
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

/** Parentheses and type annotations do not change a reference at runtime. */
const unwrap = (expression: ts.Expression) => {
	let node = expression;
	while (
		ts.isParenthesizedExpression(node) ||
		ts.isAsExpression(node) ||
		ts.isSatisfiesExpression(node) ||
		ts.isTypeAssertionExpression(node) ||
		ts.isNonNullExpression(node)
	) {
		node = node.expression;
	}
	return node;
};

/** Compare simple references without evaluating the documented expression.
 * Normalize each receiver and literal key, but keep computed keys distinct. */
const referenceOf = (
	expression: ts.Expression,
	file: ts.SourceFile,
): string | undefined => {
	const node = unwrap(expression);
	if (ts.isIdentifier(node)) return node.text;
	if (
		!ts.isPropertyAccessExpression(node) &&
		!ts.isElementAccessExpression(node)
	)
		return undefined;

	const receiver = unwrap(node.expression);
	const base = referenceOf(receiver, file) ?? receiver.getText(file);
	const key = ts.isPropertyAccessExpression(node)
		? node.name
		: unwrap(node.argumentExpression);
	const name =
		(ts.isPropertyAccessExpression(node) && ts.isIdentifier(key)) ||
		ts.isStringLiteral(key) ||
		ts.isNumericLiteral(key)
			? JSON.stringify(key.text)
			: key.getText(file);
	return `${base}[${name}]`;
};

/** Parse a comment as the argument list of a call, so commas inside values
 * stay inside their own argument. */
const expectedArguments = (text: string) => {
	const code = `log(${text})`;
	if (compile(code).diagnostics?.length) return;
	const file = ts.createSourceFile("expected.ts", code, ts.ScriptTarget.ES2022);
	const [statement] = file.statements;
	if (
		file.statements.length !== 1 ||
		!statement ||
		!ts.isExpressionStatement(statement) ||
		!ts.isCallExpression(statement.expression)
	)
		return;
	return statement.expression.arguments.map((arg) => ({
		text: arg.getText(file),
		reference: referenceOf(arg, file),
	}));
};

/**
 * `[8n] (42 % 17)` and `[8n] - wrapped` document the value `[8n]`. The
 * explanation is not checked.
 */
const readings = (comment: string) => {
	const value = comment.replace(/\s+\((?:[^()]|\([^()]*\))*\)$/, "");
	const texts = [comment, value, value.replace(/\s+- .*$/, "")];
	return [...new Set(texts)].flatMap((text) => {
		const args = expectedArguments(text);
		return args?.length ? [args] : [];
	});
};

/** Recognize dot and literal bracket access even if a branch never runs. */
const receiverOf = (target: ts.Expression, property: string) => {
	if (ts.isPropertyAccessExpression(target) && target.name.text === property)
		return target.expression;
	if (
		ts.isElementAccessExpression(target) &&
		ts.isStringLiteral(target.argumentExpression) &&
		target.argumentExpression.text === property
	)
		return target.expression;
	return undefined;
};

const isConsoleLog = (target: ts.Expression) => {
	const receiver = receiverOf(target, "log");
	if (!receiver) return false;
	if (ts.isIdentifier(receiver)) return receiver.text === "console";
	const owner = receiverOf(receiver, "console");
	return !!owner && ts.isIdentifier(owner) && owner.text === "globalThis";
};

/** Instrument standalone calls, including those in branches that never run. */
const instrumentLogs = ({ body, line }: Example) => {
	const source = ts.createSourceFile(
		"example.ts",
		body,
		ts.ScriptTarget.ES2022,
	);
	const lines = body.split("\n");
	let count = 0;
	const visit = (node: ts.Node): void => {
		if (ts.isCallExpression(node) && isConsoleLog(node.expression)) {
			const start = source.getLineAndCharacterOfPosition(node.getStart(source));
			const end = source.getLineAndCharacterOfPosition(node.end);
			const at = line + start.line;
			if (
				!ts.isPropertyAccessExpression(node.expression) ||
				!ts.isIdentifier(node.expression.expression)
			)
				throw new Error(`line ${at}: use console.log directly`);
			const text = lines[start.line] ?? "";
			const tail = /^;\s*(?:\/\/\s*(.*))?$/.exec(text.slice(end.character));
			if (
				start.line !== end.line ||
				text.slice(0, start.character).trim() ||
				!tail
			)
				throw new Error(`line ${at}: write the call on one line, with \`;\``);
			// Evaluate comments in place because they may use the example's names.
			const args = node.arguments.map((arg) => arg.getText(source));
			const references = node.arguments.map((arg) => referenceOf(arg, source));
			const values = readings(tail[1] ?? "");
			const documented = values.map((expected) => {
				for (const [index, arg] of expected.entries()) {
					if (
						arg.reference !== undefined &&
						arg.reference === references[index]
					)
						throw new Error(
							`line ${at}: document an independent expected value`,
						);
				}
				return `() => [${expected.map((arg) => arg.text).join(", ")}]`;
			});
			lines[start.line] = `$log(${at}, [${documented}], [${args}]);`;
			count++;
		}
		ts.forEachChild(node, visit);
	};
	visit(source);
	return { checked: lines.join("\n"), count };
};

const runExample = async (example: Example): Promise<void> => {
	const { line, imports } = example;
	const { checked, count } = instrumentLogs(example);
	expect(count, `logs at line ${line}`).toBeGreaterThan(0);
	const modules = new Map<string, unknown>();
	for (const [, specifier = ""] of imports.matchAll(/from ['"]([^'"]+)['"]/g))
		modules.set(specifier, await loadPublicModule(specifier));

	const { outputText, diagnostics = [] } = compile(
		`${imports}\n{\n${checked}\n}`,
	);
	const [invalid] = diagnostics;
	if (invalid)
		throw new Error(
			`line ${line}: ${ts.flattenDiagnosticMessageText(invalid.messageText, " ")}`,
		);

	const visited = new Set<number>();
	const log = (at: number, documented: (() => unknown)[], actual: unknown) => {
		for (const read of documented) {
			let value: unknown;
			try {
				value = read();
			} catch {
				// Prose can parse as code: `MAX (copied)` is a call. Try without it.
				continue;
			}
			// Later code may mutate the value, so compare immediately.
			expect(actual, `line ${at}: logged value`).toStrictEqual(value);
			visited.add(at);
			return;
		}
		throw new Error(`line ${at}: the comment does not document a value`);
	};
	// The example may catch exceptions. Keep assertion failures outside its control.
	let failure: unknown;
	compileFunction(outputText, ["require", "exports", "$log", "console"])(
		(specifier: string) => modules.get(specifier),
		{},
		(...args: Parameters<typeof log>) => {
			try {
				log(...args);
			} catch (error) {
				failure ??= error;
			}
		},
		// Indirect calls cannot be checked against a source comment.
		{
			log: () => {
				failure ??= new Error(`line ${line}: use console.log directly`);
			},
		},
	);
	if (failure) throw failure;
	expect(visited.size, `logs checked at line ${line}`).toBe(count);
};

/** Every example must log something, and each value must match its comment. */
export const expectExamplesToRun = async (page: string): Promise<void> => {
	const examples = examplesOf(page);
	expect(examples.length, "examples on the page").toBeGreaterThan(0);
	for (const example of examples) await runExample(example);
};
