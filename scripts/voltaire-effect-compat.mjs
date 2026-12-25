#!/usr/bin/env node
/**
 * Checks that a voltaire-effect version installs and loads beside given
 * versions of its peers. Publishes nothing. See docs/VOLTAIRE_EFFECT_MIGRATION.md.
 *
 *   node scripts/voltaire-effect-compat.mjs --tarball voltaire-effect-2.0.0.tgz \
 *     --voltaire 0.4.0,0.7.0 --effect 4.1.1,4.2.2
 *   node scripts/voltaire-effect-compat.mjs --spec voltaire-effect@1.0.1 \
 *     --voltaire 0.4.0 --effect 3.22.6
 *
 * --tarball also checks the packed manifest offline before any install.
 * --skip ./native,./jsonrpc leaves out subpaths known not to load in Node.
 * Installs run in a temporary directory, with lifecycle scripts disabled. The
 * directory is kept, so its lockfiles can be inspected.
 */
import { execFile, execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { parseArgs, promisify } from "node:util";

const run = promisify(execFile);
const PEERS = ["@tevm/voltaire", "effect"];

/**
 * @param {unknown} target An exports entry: a string or a conditions object.
 * @returns {string[]}
 */
function targets(target) {
	if (typeof target === "string") return [target];
	if (target === null || typeof target !== "object") return [];
	return Object.values(target).flatMap(targets);
}

/**
 * Problems that make a packed manifest unsafe to publish.
 * @param {Record<string, any>} manifest
 * @param {string[]} files Packed paths, relative to the package root.
 * @returns {string[]}
 */
export function checkManifest(manifest, files) {
	const problems = [];
	for (const field of [
		"dependencies",
		"peerDependencies",
		"optionalDependencies",
	]) {
		for (const [name, range] of Object.entries(manifest[field] ?? {})) {
			if (String(range).startsWith("workspace:")) {
				problems.push(`${field}: ${name} is still "${range}"`);
			}
		}
	}
	for (const name of PEERS) {
		const range = manifest.peerDependencies?.[name];
		if (!range) problems.push(`peerDependencies: ${name} is missing`);
		else if (/^[=v\s]*\d+\.\d+\.\d+[-+.\w]*$/.test(range)) {
			problems.push(
				`peerDependencies: ${name} is pinned to exactly ${range}; use a range`,
			);
		}
	}
	const packed = new Set(files);
	for (const [subpath, target] of Object.entries(manifest.exports ?? {})) {
		for (const file of targets(target)) {
			if (!packed.has(file.replace(/^\.\//, ""))) {
				problems.push(`exports: ${subpath} points at missing ${file}`);
			}
		}
	}
	return problems;
}

/**
 * Importable subpaths: no package.json and no wildcard patterns.
 * @param {Record<string, any>} manifest
 * @param {string[]} [skip]
 */
export function importableSubpaths(manifest, skip = []) {
	return Object.keys(manifest.exports ?? {}).filter(
		(key) =>
			key !== "./package.json" && !key.includes("*") && !skip.includes(key),
	);
}

/** @param {string | undefined} value */
const list = (value) => (value ? value.split(",").map((v) => v.trim()) : []);

/** @param {string} tarball */
function readTarball(tarball) {
	const tar = (/** @type {string[]} */ ...args) =>
		execFileSync("tar", args, { encoding: "utf8", maxBuffer: 1 << 26 });
	return {
		manifest: JSON.parse(tar("-xzOf", tarball, "package/package.json")),
		files: tar("-tzf", tarball)
			.split("\n")
			.map((file) => file.replace(/^package\//, "")),
	};
}

/**
 * @param {string} dir
 * @param {string[]} specs
 * @param {string[]} skip
 * @returns {Promise<string[]>} Failures. Empty when everything loads.
 */
async function checkInstall(dir, specs, skip) {
	mkdirSync(dir);
	writeFileSync(
		path.join(dir, "package.json"),
		'{"name":"compat","private":true,"type":"module"}\n',
	);
	const flags = ["--ignore-scripts", "--no-audit", "--no-fund"];
	try {
		await run("npm", ["install", ...flags, ...specs], { cwd: dir });
	} catch (error) {
		const text = `${/** @type {any} */ (error).stderr}`;
		const lines = text.split("\n").filter((l) => /error (code|peer)/.test(l));
		return [`install: ${lines.join("; ") || text.trim()}`];
	}
	const manifest = JSON.parse(
		readFileSync(
			path.join(dir, "node_modules/voltaire-effect/package.json"),
			"utf8",
		),
	);
	const results = await Promise.all(
		importableSubpaths(manifest, skip).map(async (subpath) => {
			const name = `voltaire-effect${subpath.slice(1)}`;
			const code = `await import(${JSON.stringify(name)})`;
			try {
				await run(process.execPath, ["--input-type=module", "-e", code], {
					cwd: dir,
				});
				return [];
			} catch (error) {
				const text = `${/** @type {any} */ (error).stderr}`;
				return [`${name}: ${text.match(/^\w*Error.*$/m)?.[0] ?? text.trim()}`];
			}
		}),
	);
	return results.flat();
}

/** @param {string[]} args */
async function main(args) {
	const { values } = parseArgs({
		args,
		options: {
			tarball: { type: "string" },
			spec: { type: "string" },
			voltaire: { type: "string" },
			effect: { type: "string" },
			skip: { type: "string" },
		},
	});
	const voltaires = list(values.voltaire);
	const effects = list(values.effect);
	if (
		!values.tarball === !values.spec ||
		voltaires.length === 0 ||
		effects.length === 0
	) {
		process.stderr.write(
			"Usage: voltaire-effect-compat.mjs (--tarball <file> | --spec <name@version>) --voltaire <versions> --effect <versions> [--skip <subpaths>]\n",
		);
		return 2;
	}
	let failed = false;
	const report = (
		/** @type {string} */ label,
		/** @type {string[]} */ problems,
	) => {
		if (problems.length > 0) failed = true;
		process.stdout.write(`${problems.length > 0 ? "FAIL" : "ok  "} ${label}\n`);
		for (const problem of problems) process.stdout.write(`     ${problem}\n`);
	};
	let spec = values.spec ?? "";
	if (values.tarball) {
		spec = path.resolve(values.tarball);
		const { manifest, files } = readTarball(spec);
		report("manifest", checkManifest(manifest, files));
	}
	const root = mkdtempSync(path.join(tmpdir(), "voltaire-effect-compat-"));
	const jobs = voltaires.flatMap((voltaire) =>
		effects.map(async (effect) => {
			const specs = [spec, `@tevm/voltaire@${voltaire}`, `effect@${effect}`];
			const dir = path.join(root, `voltaire-${voltaire}-effect-${effect}`);
			return {
				label: `@tevm/voltaire@${voltaire} effect@${effect}`,
				problems: await checkInstall(dir, specs, list(values.skip)),
			};
		}),
	);
	for (const { label, problems } of await Promise.all(jobs)) {
		report(label, problems);
	}
	process.stdout.write(`Installs kept in ${root}\n`);
	return failed ? 1 : 0;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
	process.exitCode = await main(process.argv.slice(2));
}
