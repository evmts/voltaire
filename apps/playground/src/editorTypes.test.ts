// @vitest-environment node
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import ts from "typescript";
import { expect, it } from "vitest";
import { getAllSpecifiers } from "./runtime/ModuleRegistry.js";

it("provides the runtime registry through one self-contained editor declaration", () => {
	const app = fileURLToPath(new URL("../", import.meta.url));
	execFileSync(process.execPath, ["editor-types.mjs"], { cwd: app });
	const bundle = join(app, "public/voltaire.d.ts");
	const declarations = readFileSync(bundle, "utf8");
	const names = new Set(
		[...declarations.matchAll(/^declare module "([^"]+)"/gm)].map(
			(match) => match[1],
		),
	);
	for (const name of getAllSpecifiers()) {
		expect(names.has(name), name).toBe(true);
		expect(names.has(`@tevm/${name}`), name).toBe(true);
	}

	// Use a file outside the workspace so installed modules cannot mask a missing type.
	const dir = mkdtempSync(join(tmpdir(), "voltaire-editor-"));
	try {
		const example = join(dir, "example.ts");
		writeFileSync(
			example,
			`
			import { Hex, Bytecode } from "@tevm/voltaire";
			import { Address } from "voltaire/Address";
			import * as wasm from "@tevm/voltaire/wasm";
			Hex.fromBytes(new Uint8Array(2));
			Address.fromHex("0x0000000000000000000000000000000000000000");
			void Bytecode;
			void wasm;
		`,
		);
		const program = ts.createProgram([example, bundle], {
			target: ts.ScriptTarget.ESNext,
			module: ts.ModuleKind.ESNext,
			strict: true,
			skipLibCheck: true,
			types: [],
			noEmit: true,
		});
		expect(ts.getPreEmitDiagnostics(program).map((d) => d.messageText)).toEqual(
			[],
		);
	} finally {
		rmSync(dir, { force: true, recursive: true });
	}
}, 90_000);
