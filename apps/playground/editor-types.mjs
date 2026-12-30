import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import ts from "typescript";

// Monaco accepts a single ambient declaration file via compilerOptions.types.
// Bundle reachable declarations so the worker can resolve internal imports
// without requesting thousands of files from the server.
const app = dirname(fileURLToPath(import.meta.url));
const library = resolve(app, "../../packages/voltaire-ts");
const entry = resolve(library, "src/index.ts");
// Resolve the library's ambient type dependencies from its own workspace.
process.chdir(library);
const config = ts.readConfigFile(
	resolve(library, "tsconfig.json"),
	ts.sys.readFile,
);
if (config.error) throw new Error(String(config.error.messageText));
const { options, errors } = ts.parseJsonConfigFileContent(
	config.config,
	ts.sys,
	library,
	{
		module: ts.ModuleKind.System,
		moduleResolution: ts.ModuleResolutionKind.Node10,
		moduleDetection: ts.ModuleDetectionKind.Force,
		resolveJsonModule: false,
		isolatedModules: false,
		verbatimModuleSyntax: false,
		declaration: true,
		declarationMap: false,
		emitDeclarationOnly: true,
		outFile: "voltaire.d.ts",
	},
);
const program = ts.createProgram([entry], options);
const diagnostics = [...errors, ...ts.getPreEmitDiagnostics(program)];
let declarations = "";
const result = program.emit(undefined, (_, content) => {
	declarations = content;
});
diagnostics.push(...result.diagnostics);
if (diagnostics.length || !declarations) {
	throw new Error(
		ts.formatDiagnostics(diagnostics, ts.createCompilerHost(options)) ||
			"No declarations emitted",
	);
}

const checker = program.getTypeChecker();
const sourceFile = program.getSourceFile(entry);
const root = checker.getSymbolAtLocation(sourceFile);
const modules = new Set(
	[...declarations.matchAll(/^declare module "([^"]+)"/gm)].map(
		([, name]) => name,
	),
);

// Match ModuleRegistry's public names and the executor's optional @tevm/ prefix.
function expose(path, body) {
	for (const prefix of ["voltaire", "@tevm/voltaire"]) {
		declarations += `declare module "${prefix}${path}" { ${body} }\n`;
	}
}

expose("", 'export * from "index";');
expose("/wasm", 'export * from "wasm/index";');
for (const symbol of checker.getExportsOfModule(root)) {
	const name = symbol.name;
	if (name === "wasm" || name === "default") continue;
	const type = checker.getTypeOfSymbolAtLocation(symbol, sourceFile);
	if (!(type.flags & (ts.TypeFlags.Object | ts.TypeFlags.Intersection)))
		continue;
	const source = ["primitives/", "crypto/", ""]
		.map((base) => `${base}${name}/index`)
		.find((id) => modules.has(id));
	const members = source ? `export * from "${source}";` : "";
	expose(
		`/${name}`,
		`export { ${name}, ${name} as default } from "index"; ${members}`,
	);
}

mkdirSync(resolve(app, "public"), { recursive: true });
writeFileSync(resolve(app, "public/voltaire.d.ts"), declarations);
