import { describe, expect, it } from "vitest";
import { expectExamplesToRun } from "./run-example.js";

const page = (code: string) => ["# Example", "```ts", code, "```"].join("\n");

describe("documentation examples", () => {
	it("counts calls, ignoring the same text in strings and comments", async () => {
		await expectExamplesToRun(
			page(
				[
					"// console.log(0);",
					'console.log("console.log("); // "console.log("',
					"console.log(42n); // 42n (the result)",
				].join("\n"),
			),
		);
	});

	it.each([
		["no output", "const n = 1;"],
		["unreachable output", "if (false) {\n  console.log(42); // 42\n}"],
		["a wrong expectation", "console.log(42); // 41"],
		["an undocumented value", "console.log(42);"],
	])("rejects %s with the page line", async (_, code) => {
		await expect(expectExamplesToRun(page(code))).rejects.toThrow(/line 3/);
	});
});
