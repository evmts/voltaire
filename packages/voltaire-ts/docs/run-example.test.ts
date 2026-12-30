import { describe, expect, it } from "vitest";
import { examplesOf, expectExamplesToRun } from "./run-example.js";

const page = (...lines: string[]) =>
	["# Example", "```ts", ...lines, "```"].join("\n");

describe("documentation examples", () => {
	it("ignores log text in strings and comments", async () => {
		await expectExamplesToRun(
			page(
				"// console.log(0);",
				"/*",
				"console.log(0); // 1",
				"*/",
				'console.log("console.log("); // "console.log("',
				"console.log(42n); // 42n (the result)",
			),
		);
	});

	it("compares each argument even when a value contains commas", async () => {
		await expectExamplesToRun(
			page(
				"const stack = [[1n, 2n]];",
				'console.log(stack[0], "a,b"); // [1n, 2n], "a,b"',
			),
		);
	});

	it("checks examples with fence metadata alongside plain examples", async () => {
		const examples = [
			page("console.log(1); // 1"),
			'```typescript title="stack.ts"',
			"console.log(1); // 2",
			"```",
		].join("\n");
		await expect(expectExamplesToRun(examples)).rejects.toThrow(
			/line 6: logged value/,
		);
	});

	it("preserves headings and output line numbers on a CRLF page", async () => {
		const doc = [
			"## Implementation",
			"```ts",
			"export const sample = 1;",
			"```",
			"## Examples",
			page(
				"import { add } from '@tevm/voltaire/evm/arithmetic';",
				"console.log(typeof add); // 'function'",
			),
		].join("\n");
		const windows = doc.replaceAll("\n", "\r\n");
		expect(examplesOf(windows)).toEqual(examplesOf(doc));
		await expectExamplesToRun(windows);
		await expect(
			expectExamplesToRun(windows.replace("// 'function'", "// 'number'")),
		).rejects.toThrow(/line 9: logged value/);
	});

	it.each([
		["result", "(result)"],
		["result", "result!"],
		["result", "result as number"],
		["result", "(result satisfies number)"],
		["result", "<number>result"],
		["(result)", "result"],
		["stack[0]", "((stack[0] as number)!)"],
		["(row.value as number)", "row.value"],
		["row.value", "row!.value"],
		["(row as typeof row).value", 'row["value"]'],
		["stack[ 0 ]", "stack[0]"],
	])("rejects %s checked against %s", async (actual, expected) => {
		const example = page(
			"const result = 7, stack = [7], row = { value: 7 };",
			`console.log(${actual}); // ${expected}`,
		);
		await expect(expectExamplesToRun(example)).rejects.toThrow(
			/line 4: .*independent/,
		);
	});

	it("accepts independent references, literals and explanatory text", async () => {
		await expectExamplesToRun(
			page(
				"const actual = 7, expected = 7;",
				"console.log((actual), 7); // (expected as number), 7",
				"console.log(actual); // 7 (seven)",
				"const obj = { key: 7, other: 7 }, key = 'other';",
				"console.log(obj.key); // obj[key]",
			),
		);
	});

	it.each([
		[
			"an indexed self-comparison",
			"const stack = [1];\nconsole.log(stack[0]); // stack[0]",
			/line 4: .*independent/,
		],
		[
			"a self-comparison in one of two arguments",
			"const a = 1, b = 5;\nconsole.log(a, b); // a, 5",
			/line 4: .*independent/,
		],
		[
			"a caught indirect log",
			"console.log(1); // 1\nconst c = console; try { c.log(2); } catch {}",
			/line 3: use console.log directly/,
		],
		[
			"a self-comparison",
			"const result = 7;\nconsole.log(result); // result",
			/line 4: .*independent/,
		],
		[
			"a caught mismatch",
			"for (const value of [1, 2]) {\ntry {\nconsole.log(value); // 1\n} catch {}\n}",
			/line 5: logged value/,
		],
		[
			"bracket notation",
			'console.log(1); // 1\nif (false) console["log"](2);',
			/line 4: use console.log directly/,
		],
		[
			"a global log",
			"console.log(1); // 1\nif (false) globalThis.console.log(2);",
			/line 4: use console.log directly/,
		],
		["no output", "const n = 1;", /logs at line 3/],
		[
			"unreachable output",
			"if (false) {\n  console.log(42); // 42\n}",
			/logs checked at line 3/,
		],
		["a wrong expectation", "console.log(42); // 41", /line 3: logged value/],
		[
			"an undocumented value",
			"console.log(42);",
			/line 3: the comment does not document a value/,
		],
	])("rejects %s with the page line", async (_, code, reason) => {
		await expect(expectExamplesToRun(page(code))).rejects.toThrow(reason);
	});

	it.each(["true", "false"])(
		"rejects an unsupported call even inside if (%s)",
		async (condition) => {
			const example = page(
				"console.log(1); // 1",
				`if (${condition}) {`,
				"  console.log(",
				"    2",
				"  ); // 3",
				"}",
			);
			await expect(expectExamplesToRun(example)).rejects.toThrow(
				/line 5: write the call on one line/,
			);
		},
	);
});
