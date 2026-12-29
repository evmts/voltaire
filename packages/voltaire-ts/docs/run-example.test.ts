import { describe, expect, it } from "vitest";
import { expectExamplesToRun } from "./run-example.js";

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

	it.each([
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
