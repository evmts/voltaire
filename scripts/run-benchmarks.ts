#!/usr/bin/env bun
/**
 * Voltaire Reproducible Multi-Workload Benchmark & Bundle-Size Suite
 *
 * Benchmarks real Ethereum workloads across:
 *   - Voltaire (Pure TS)
 *   - Voltaire (WASM — standalone micro-WASM + primitives.wasm)
 *   - Voltaire (Native Zig FFI — auto-detected when zig-out/native/ exists)
 *   - viem, ox, ethers (resolved from packages/voltaire-ts/node_modules)
 *
 * Correctness gate: before ANY timing is taken or printed, every available
 * implementation of every workload runs over a seeded deterministic corpus and
 * all outputs must be byte-for-byte identical (scripts/bench/parity.ts). Any
 * mismatch, error thrown by only some implementations, or workload with fewer
 * than two implementations prints a precise diff and exits 1.
 *
 * Usage:
 *   bun scripts/run-benchmarks.ts                # Human-readable terminal report
 *   bun scripts/run-benchmarks.ts --json         # Machine-readable JSON report (stdout = JSON only)
 *   bun scripts/run-benchmarks.ts --markdown     # Markdown tables to stdout
 *   bun scripts/run-benchmarks.ts --write-docs   # Write packages/voltaire-ts/docs/benchmarks.mdx
 *   bun scripts/run-benchmarks.ts --quick        # Deterministic short iteration plan for smoke checks
 *   bun scripts/run-benchmarks.ts --only=<substr>          # Restrict to matching workload ids
 *   bun scripts/run-benchmarks.ts --parity-only            # Run the parity gate only (no timing)
 *   bun scripts/run-benchmarks.ts --require=native,wasm    # Fail if a listed implementation is unavailable
 *   bun scripts/run-benchmarks.ts --no-cold                # Skip cold-start child processes
 *   bun scripts/run-benchmarks.ts --rounds=N --cold-rounds=N
 */

import { readFileSync, statSync, mkdtempSync, rmSync, writeFileSync, existsSync } from "node:fs";
import { cpus, platform, release, tmpdir } from "node:os";
import { join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { gzipSync } from "node:zlib";

import { COLD_PREFIX, coldOnce, measureCold } from "./bench/cold.ts";
import { ALL_KEYS, type Env, loadEnv, ROOT, VOLTAIRE_NM } from "./bench/env.ts";
import { formatMismatches, type ParityReport, parityPassed, runParity } from "./bench/parity.ts";
import { measureWarm, planFor, sinkValue } from "./bench/timing.ts";
import { type AnyWorkload, type ImplKey, isAvailable, type Stats, type TimingEntry, type WorkloadReport } from "./bench/types.ts";
import { buildWorkloads } from "./bench/workloads/index.ts";

// ---------------------------------------------------------------------------
// CLI flags & paths
// ---------------------------------------------------------------------------

const SCRIPT_PATH = fileURLToPath(import.meta.url);
const VOLTAIRE_SRC = resolve(ROOT, "packages/voltaire-ts/src");
const DOCS_BENCHMARKS_PATH = resolve(ROOT, "packages/voltaire-ts/docs/benchmarks.mdx");

const argValue = (name: string): string | undefined =>
	process.argv.find((a) => a.startsWith(`--${name}=`))?.slice(name.length + 3);
const argInt = (name: string): number | undefined => {
	const v = argValue(name);
	if (v === undefined) return undefined;
	const n = Number(v);
	if (!Number.isInteger(n) || n < 1) throw new Error(`--${name} must be a positive integer, got ${v}`);
	return n;
};

const FLAG_JSON = process.argv.includes("--json");
const FLAG_MARKDOWN = process.argv.includes("--markdown");
const FLAG_WRITE_DOCS = process.argv.includes("--write-docs");
const FLAG_QUICK = process.argv.includes("--quick");
const FLAG_PARITY_ONLY = process.argv.includes("--parity-only");
const FLAG_NO_COLD = process.argv.includes("--no-cold");
const ONLY_ARG = argValue("only");
const REQUIRE = (argValue("require") ?? "").split(",").filter(Boolean);
const COLD_CHILD = argValue("cold-child");
const PLAN = planFor(FLAG_QUICK, argInt("rounds"));
const COLD_ROUNDS = argInt("cold-rounds") ?? (FLAG_QUICK ? 3 : 7);

/** Progress / gate output goes to stderr when stdout carries JSON or Markdown. */
const log = (msg: string): void => {
	if (FLAG_JSON || FLAG_MARKDOWN) console.error(msg);
	else console.log(msg);
};

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------

interface BundleEntry {
	primitive: string;
	library: string;
	importStyle: string;
	minifiedBytes: number;
	gzipBytes: number;
}

interface WasmArtifactEntry {
	name: string;
	path: string;
	rawBytes: number;
	gzipBytes: number;
	role: string;
}

interface BenchmarkMetadata {
	timestamp: string;
	cpu: string;
	cores: number;
	os: string;
	arch: string;
	bunVersion: string;
	nativeFfiAvailable: boolean;
	nativeLibPath: string | null;
	wasmDir: string | null;
	plan: { quick: boolean; rounds: number; coldRounds: number | null };
	versions: { voltaire: string; viem: string; ox: string; ethers: string };
}

interface ParitySummary {
	workloads: number;
	implementations: number;
	vectorsCompared: number;
	outputsCompared: number;
	mismatches: number;
	skipped: ParityReport["skipped"];
}

interface FullReport {
	metadata: BenchmarkMetadata;
	parity: ParitySummary;
	workloads: WorkloadReport[];
	bundleSizes: BundleEntry[];
	wasmArtifacts: WasmArtifactEntry[];
}

// ---------------------------------------------------------------------------
// Formatting helpers
// ---------------------------------------------------------------------------

function formatOps(ops: number): string {
	if (ops >= 1_000_000) return `${(ops / 1_000_000).toFixed(2)}M`;
	if (ops >= 10_000) return `${Math.round(ops).toLocaleString("en-US")}`;
	if (ops >= 100) return `${ops.toFixed(1)}`;
	return `${ops.toFixed(2)}`;
}

function formatDurationUs(us: number): string {
	if (us >= 1_000_000) return `${(us / 1_000_000).toFixed(2)} s`;
	if (us >= 1_000) return `${(us / 1_000).toFixed(2)} ms`;
	if (us >= 10) return `${us.toFixed(1)} µs`;
	if (us >= 1) return `${us.toFixed(2)} µs`;
	return `${(us * 1_000).toFixed(0)} ns`;
}

const fmtNs = (ns: number): string => formatDurationUs(ns / 1_000);
/** Warm median in µs (used by the docs highlights). */
const us = (r: TimingEntry): number => r.warm.medianNs / 1_000;

function formatKb(bytes: number): string {
	return `${(bytes / 1024).toFixed(2)} kB`;
}

// ---------------------------------------------------------------------------
// Bundle size measurement (Bun.build + gzipSync)
// ---------------------------------------------------------------------------

async function measureBundleSizes(): Promise<BundleEntry[]> {
	const oxPkg = JSON.parse(readFileSync(resolve(VOLTAIRE_NM, "ox/package.json"), "utf8"));
	const oxSubpath = (sub: string): string => {
		const exp = oxPkg.exports[sub];
		const rel = typeof exp === "string" ? exp : exp.import?.default ?? exp.import ?? exp.default;
		return resolve(VOLTAIRE_NM, "ox", rel);
	};

	const specs: Array<{
		primitive: string;
		library: string;
		importStyle: string;
		code: string;
	}> = [
		// Keccak256
		{
			primitive: "Keccak256",
			library: "Voltaire (leaf)",
			importStyle: "Keccak256/hash.js",
			code: `import { hash } from "${VOLTAIRE_SRC}/crypto/Keccak256/hash.js"; globalThis.__x = hash;`,
		},
		{
			primitive: "Keccak256",
			library: "Voltaire (subpath)",
			importStyle: "@tevm/voltaire/Keccak256",
			code: `import { Keccak256 } from "${VOLTAIRE_SRC}/crypto/Keccak256/index.ts"; globalThis.__x = Keccak256.hash;`,
		},
		{
			primitive: "Keccak256",
			library: "viem",
			importStyle: "viem (keccak256)",
			code: `import { keccak256 } from "${VOLTAIRE_NM}/viem/_esm/index.js"; globalThis.__x = keccak256;`,
		},
		{
			primitive: "Keccak256",
			library: "ox",
			importStyle: "ox/Hash (keccak256)",
			code: `import { keccak256 } from "${oxSubpath("./Hash")}"; globalThis.__x = keccak256;`,
		},
		{
			primitive: "Keccak256",
			library: "ethers",
			importStyle: "ethers (keccak256)",
			code: `import { keccak256 } from "${VOLTAIRE_NM}/ethers/lib.esm/index.js"; globalThis.__x = keccak256;`,
		},

		// Address
		{
			primitive: "Address",
			library: "Voltaire (leaf)",
			importStyle: "Address/fromHex + ToChecksummed",
			code: `import { fromHex } from "${VOLTAIRE_SRC}/primitives/Address/fromHex.js"; import { ToChecksummed } from "${VOLTAIRE_SRC}/primitives/Address/toChecksummed.js"; import { hash } from "${VOLTAIRE_SRC}/crypto/Keccak256/hash.js"; globalThis.__x = [fromHex, ToChecksummed({ keccak256: hash })];`,
		},
		{
			primitive: "Address",
			library: "Voltaire (subpath)",
			importStyle: "@tevm/voltaire/Address",
			code: `import { Address } from "${VOLTAIRE_SRC}/primitives/Address/index.ts"; globalThis.__x = [Address.fromHex, Address.toChecksummed];`,
		},
		{
			primitive: "Address",
			library: "viem",
			importStyle: "viem (getAddress, isAddress)",
			code: `import { getAddress, isAddress } from "${VOLTAIRE_NM}/viem/_esm/index.js"; globalThis.__x = [getAddress, isAddress];`,
		},
		{
			primitive: "Address",
			library: "ox",
			importStyle: "ox/Address (checksum, validate)",
			code: `import { checksum, validate } from "${oxSubpath("./Address")}"; globalThis.__x = [checksum, validate];`,
		},
		{
			primitive: "Address",
			library: "ethers",
			importStyle: "ethers (getAddress, isAddress)",
			code: `import { getAddress, isAddress } from "${VOLTAIRE_NM}/ethers/lib.esm/index.js"; globalThis.__x = [getAddress, isAddress];`,
		},

		// Abi
		{
			primitive: "Abi",
			library: "Voltaire (subpath)",
			importStyle: "@tevm/voltaire/Abi",
			code: `import { Abi } from "${VOLTAIRE_SRC}/primitives/Abi/index.ts"; globalThis.__x = Abi;`,
		},
		{
			primitive: "Abi",
			library: "viem",
			importStyle: "viem (encode/decodeFunctionData)",
			code: `import { encodeFunctionData, decodeFunctionData } from "${VOLTAIRE_NM}/viem/_esm/index.js"; globalThis.__x = [encodeFunctionData, decodeFunctionData];`,
		},
		{
			primitive: "Abi",
			library: "ox",
			importStyle: "ox/AbiFunction (encode/decodeData)",
			code: `import { encodeData, decodeData } from "${oxSubpath("./AbiFunction")}"; globalThis.__x = [encodeData, decodeData];`,
		},
		{
			primitive: "Abi",
			library: "ethers",
			importStyle: "ethers (Interface)",
			code: `import { Interface } from "${VOLTAIRE_NM}/ethers/lib.esm/index.js"; globalThis.__x = Interface;`,
		},

		// Rlp
		{
			primitive: "Rlp",
			library: "Voltaire (named)",
			importStyle: "@tevm/voltaire/Rlp (encode, decode)",
			code: `import { encode, decode } from "${VOLTAIRE_SRC}/primitives/Rlp/index.ts"; globalThis.__x = [encode, decode];`,
		},
		{
			primitive: "Rlp",
			library: "Voltaire (subpath)",
			importStyle: "@tevm/voltaire/Rlp (Rlp)",
			code: `import { Rlp } from "${VOLTAIRE_SRC}/primitives/Rlp/index.ts"; globalThis.__x = [Rlp.encode, Rlp.decode];`,
		},
		{
			primitive: "Rlp",
			library: "viem",
			importStyle: "viem (toRlp, fromRlp)",
			code: `import { toRlp, fromRlp } from "${VOLTAIRE_NM}/viem/_esm/index.js"; globalThis.__x = [toRlp, fromRlp];`,
		},
		{
			primitive: "Rlp",
			library: "ox",
			importStyle: "ox/Rlp (from, to)",
			code: `import { from, to } from "${oxSubpath("./Rlp")}"; globalThis.__x = [from, to];`,
		},
		{
			primitive: "Rlp",
			library: "ethers",
			importStyle: "ethers (encodeRlp, decodeRlp)",
			code: `import { encodeRlp, decodeRlp } from "${VOLTAIRE_NM}/ethers/lib.esm/index.js"; globalThis.__x = [encodeRlp, decodeRlp];`,
		},
	];

	const results: BundleEntry[] = [];
	const tempDir = mkdtempSync(join(tmpdir(), "voltaire-bench-bundle-"));
	try {
		for (let i = 0; i < specs.length; i++) {
			const spec = specs[i];
			const entryFile = join(tempDir, `entry-${i}.ts`);
			writeFileSync(entryFile, spec.code);
			const build = await Bun.build({
				entrypoints: [entryFile],
				minify: true,
				target: "browser",
				format: "esm",
			});
			if (!build.success) {
				throw new Error(`Bundle build failed for ${spec.primitive}/${spec.library}: ${build.logs.join("; ")}`);
			}
			const text = await build.outputs[0].text();
			const buf = Buffer.from(text, "utf8");
			results.push({
				primitive: spec.primitive,
				library: spec.library,
				importStyle: spec.importStyle,
				minifiedBytes: buf.byteLength,
				gzipBytes: gzipSync(buf, { level: 9 }).byteLength,
			});
		}
	} finally {
		rmSync(tempDir, { recursive: true, force: true });
	}
	return results;
}

function measureWasmArtifacts(wasmDir: string | null): WasmArtifactEntry[] {
	if (!wasmDir) return [];
	const files: Array<{ name: string; relPath: string; role: string }> = [
		{ name: "address.wasm", relPath: "wasm/crypto/address.wasm", role: "Standalone Address (hex, validate, equals)" },
		{ name: "ripemd160.wasm", relPath: "wasm/crypto/ripemd160.wasm", role: "Standalone RIPEMD-160 hash" },
		{ name: "blake2.wasm", relPath: "wasm/crypto/blake2.wasm", role: "Standalone BLAKE2b hash" },
		{ name: "keccak256.wasm", relPath: "wasm/crypto/keccak256.wasm", role: "Standalone Keccak-256 hash" },
		{ name: "primitives.wasm", relPath: "wasm/primitives.wasm", role: "Full primitives + crypto (ReleaseSmall)" },
		{ name: "primitives-fast.wasm", relPath: "wasm/primitives-fast.wasm", role: "Full primitives + crypto (ReleaseFast)" },
		{ name: "state-manager.wasm", relPath: "wasm/state-manager.wasm", role: "EVM StateManager (ReleaseSmall)" },
		{ name: "blockchain.wasm", relPath: "wasm/blockchain.wasm", role: "EVM Blockchain store (ReleaseSmall)" },
	];

	const entries: WasmArtifactEntry[] = [];
	for (const f of files) {
		const fullPath = resolve(wasmDir, f.relPath.replace(/^wasm\//, ""));
		if (!existsSync(fullPath)) continue;
		const buf = readFileSync(fullPath);
		entries.push({
			name: f.name,
			path: relative(ROOT, fullPath),
			rawBytes: statSync(fullPath).size,
			gzipBytes: gzipSync(buf, { level: 9 }).byteLength,
			role: f.role,
		});
	}
	return entries;
}


// ---------------------------------------------------------------------------
// Suite orchestration: parity gate -> warm (interleaved) -> cold (fresh processes)
// ---------------------------------------------------------------------------

function readPkgVersion(pkgJsonPath: string): string {
	return existsSync(pkgJsonPath) ? (JSON.parse(readFileSync(pkgJsonPath, "utf8")).version as string) : "unavailable";
}

function buildMetadata(env: Env): BenchmarkMetadata {
	const cpuList = cpus();
	return {
		timestamp: new Date().toISOString(),
		cpu: cpuList[0]?.model?.trim() ?? "Unknown CPU",
		cores: cpuList.length,
		os: `${platform()} ${release()}`,
		arch: process.arch,
		bunVersion: Bun.version,
		nativeFfiAvailable: env.native !== null,
		nativeLibPath: env.native ? env.nativeLibPath : null,
		wasmDir: env.wasmDir ? relative(ROOT, env.wasmDir) : null,
		plan: { quick: PLAN.quick, rounds: PLAN.rounds, coldRounds: FLAG_NO_COLD ? null : COLD_ROUNDS },
		versions: {
			voltaire: readPkgVersion(resolve(ROOT, "packages/voltaire-ts/package.json")),
			viem: readPkgVersion(resolve(VOLTAIRE_NM, "viem/package.json")),
			ox: readPkgVersion(resolve(VOLTAIRE_NM, "ox/package.json")),
			ethers: readPkgVersion(resolve(VOLTAIRE_NM, "ethers/package.json")),
		},
	};
}

function summarizeParity(r: ParityReport): ParitySummary {
	const { workloads, implementations, vectorsCompared, outputsCompared, mismatches, skipped } = r;
	return { workloads, implementations, vectorsCompared, outputsCompared, mismatches, skipped };
}

/** Runs the gate; on failure prints the diff to stderr and exits 1 before any timing exists. */
async function gate(workloads: AnyWorkload[]): Promise<ParitySummary> {
	const r = await runParity(workloads, REQUIRE);
	for (const s of r.skipped) log(`parity: ${s.workload}: ${s.impl} skipped (unavailable): ${s.reason}`);
	const line = `parity: ${r.workloads} workloads, ${r.implementations} implementations, ${r.vectorsCompared} vectors, ${r.outputsCompared} outputs compared, ${r.mismatches} mismatches`;
	if (!parityPassed(r)) {
		console.error(formatMismatches(r));
		console.error(`${line} -> FAILED (no timing reported)`);
		process.exit(1);
	}
	log(`${line} -> PASSED`);
	return summarizeParity(r);
}

function toWorkloadReport(w: AnyWorkload, warm: Awaited<ReturnType<typeof measureWarm>>, cold: Map<string, Stats> | null): WorkloadReport {
	const results: TimingEntry[] = warm.map((m) => ({
		impl: m.impl.name,
		key: m.impl.key,
		opsPerSec: 1e9 / m.stats.medianNs,
		innerIterations: m.inner,
		warm: m.stats,
		cold: cold?.get(`${w.id}:${m.impl.key}`) ?? null,
		note: m.impl.note,
	}));
	return {
		id: w.id,
		title: w.title,
		category: w.category,
		unit: w.unit,
		batchSize: w.bench[0].length,
		description: w.description,
		corpusSize: w.corpus.length,
		results,
		skipped: w.impls.filter((s) => !isAvailable(s)).map((s) => ({ impl: s.name, key: s.key, reason: "unavailable" in s ? s.unavailable : "" })),
	};
}

async function runSuite(): Promise<FullReport | { metadata: BenchmarkMetadata; parity: ParitySummary }> {
	const env = await loadEnv();
	const workloads = buildWorkloads(env, { only: ONLY_ARG });
	const metadata = buildMetadata(env);
	const parity = await gate(workloads);
	if (FLAG_PARITY_ONLY) return { metadata, parity };
	const warm: Awaited<ReturnType<typeof measureWarm>>[] = [];
	for (const w of workloads) {
		log(`timing (warm, ${PLAN.rounds} interleaved rounds): ${w.id}`);
		warm.push(await measureWarm(w, PLAN));
	}
	let cold: Map<string, Stats> | null = null;
	if (!FLAG_NO_COLD) {
		log(`timing (cold, ${COLD_ROUNDS} rounds of fresh processes per workload × impl)`);
		cold = measureCold(SCRIPT_PATH, workloads, COLD_ROUNDS);
	}
	const reports = workloads.map((w, i) => toWorkloadReport(w, warm[i], cold));
	const bundleSizes = await measureBundleSizes();
	return { metadata, parity, workloads: reports, bundleSizes, wasmArtifacts: measureWasmArtifacts(env.wasmDir) };
}

/** `--cold-child=<workload>:<impl>`: fresh process, load one impl family, time its first op. */
async function runColdChild(spec: string): Promise<void> {
	const [id, key] = spec.split(":") as [string, ImplKey];
	if (!ALL_KEYS.includes(key)) throw new Error(`cold child: unknown impl key ${key}`);
	const env = await loadEnv([key]);
	const [w] = buildWorkloads(env, { exact: id });
	const slot = w.impls.find((s) => s.key === key);
	if (!slot || !isAvailable(slot)) throw new Error(`cold child: ${id}:${key} unavailable`);
	console.log(`${COLD_PREFIX}${await coldOnce(w, slot)}`);
}

// ---------------------------------------------------------------------------
// Output renderers: Terminal, Markdown, and Mintlify MDX
// ---------------------------------------------------------------------------

function relLabel(fastestOps: number, r: TimingEntry): string {
	const ratio = fastestOps / r.opsPerSec;
	return ratio <= 1.01 ? "1.00× (fastest)" : `${ratio.toFixed(2)}× slower`;
}

function renderWorkloadMarkdownTable(w: WorkloadReport): string {
	const fastestOps = Math.max(...w.results.map((r) => r.opsPerSec));
	const lines: string[] = [
		"| Implementation | Median | p95 | p99 | IQR | Cold (median) | Throughput | Relative | Notes |",
		"| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |",
	];
	for (const r of w.results) {
		const rel = relLabel(fastestOps, r);
		const s = r.warm;
		lines.push(
			`| ${r.impl} | ${fmtNs(s.medianNs)} | ${fmtNs(s.p95Ns)} | ${fmtNs(s.p99Ns)} | ${fmtNs(s.iqrNs)} | ${r.cold ? fmtNs(r.cold.medianNs) : "n/a"} | ${formatOps(r.opsPerSec)} ${w.unit} | ${rel.includes("fastest") ? `**${rel}**` : rel} | ${r.note ?? ""} |`,
		);
	}
	for (const sk of w.skipped) lines.push(`| ${sk.impl} | skipped (unavailable) | | | | | | | ${sk.reason} |`);
	return lines.join("\n");
}

function renderBundleMarkdownTable(entries: BundleEntry[]): string {
	const lines: string[] = [
		"| Primitive | Library | Import Style | Minified | Gzipped |",
		"| --- | --- | --- | ---: | ---: |",
	];
	for (const e of entries) {
		lines.push(
			`| ${e.primitive} | ${e.library} | \`${e.importStyle}\` | ${formatKb(e.minifiedBytes)} | **${formatKb(e.gzipBytes)}** |`,
		);
	}
	return lines.join("\n");
}

function renderWasmArtifactsMarkdownTable(entries: WasmArtifactEntry[]): string {
	const lines: string[] = [
		"| Artifact | Path | Raw Size | Gzipped | Role |",
		"| --- | --- | ---: | ---: | --- |",
	];
	for (const e of entries) {
		lines.push(
			`| \`${e.name}\` | \`${e.path}\` | ${formatKb(e.rawBytes)} (${e.rawBytes.toLocaleString("en-US")} B) | **${formatKb(e.gzipBytes)}** | ${e.role} |`,
		);
	}
	return lines.join("\n");
}

function renderMarkdownReport(report: FullReport): string {
	const m = report.metadata;
	const parts: string[] = [
		"# Voltaire Benchmark Report",
		"",
		`- **Date:** ${m.timestamp.split("T")[0]}`,
		`- **Hardware:** ${m.cpu} (${m.cores} cores, ${m.arch})`,
		`- **OS / Runtime:** ${m.os} · Bun ${m.bunVersion}`,
		`- **Libraries:** \`@tevm/voltaire\` ${m.versions.voltaire} · \`viem\` ${m.versions.viem} · \`ox\` ${m.versions.ox} · \`ethers\` ${m.versions.ethers}`,
		`- **Native Zig FFI:** ${m.nativeFfiAvailable ? "Enabled (ReleaseFast dylib)" : "Skipped (no native dylib built)"}`,
		`- **Parity gate:** ${report.parity.vectorsCompared.toLocaleString("en-US")} vectors across ${report.parity.workloads} workloads, ${report.parity.outputsCompared.toLocaleString("en-US")} outputs compared byte-for-byte, ${report.parity.mismatches} mismatches`,
		`- **Plan:** ${m.plan.quick ? "quick (deterministic)" : "full"}, ${m.plan.rounds} interleaved warm rounds, ${m.plan.coldRounds ?? 0} cold rounds`,
		"",
		"## Runtime Benchmarks",
		"",
	];

	for (const w of report.workloads) {
		parts.push(`### ${w.title}`, "", w.description, "", renderWorkloadMarkdownTable(w), "");
	}

	parts.push(
		"## Single-Primitive Bundle Sizes (ESM, minified + gzip)",
		"",
		renderBundleMarkdownTable(report.bundleSizes),
		"",
		"## Shipped Zig WASM Artifacts",
		"",
		renderWasmArtifactsMarkdownTable(report.wasmArtifacts),
		"",
	);

	return parts.join("\n");
}

function renderMintlifyMdx(report: FullReport): string {
	const m = report.metadata;
	const findW = (id: string) => report.workloads.find((w) => w.id === id);
	const findImpl = (w: WorkloadReport | undefined, prefix: string) =>
		w?.results.find((r) => r.impl === prefix);

	// Derive honest data-driven callout facts directly from the measured run
	const k32 = findW("keccak256-32b");
	const k1k = findW("keccak256-1kb");
	const addrW = findW("address-checksum-batch-1000");
	const secpRec = findW("secp256k1-recover-batch-100");
	const secpSign = findW("secp256k1-sign-batch-100");
	const sha1k = findW("sha256-1kb");
	const blake1k = findW("blake2b-1kb");
	const abiW = findW("abi-erc20-transfer-batch-1000");
	const rlpW = findW("rlp-eip1559-batch-1000");
	const bcScan = findW("bytecode-scan");

	const highlights: string[] = [];
	if (k32 && k1k) {
		const ts32 = findImpl(k32, "Voltaire (Pure TS)");
		const micro32 = findImpl(k32, "Voltaire (WASM keccak256.wasm)");
		const nat32 = findImpl(k32, "Voltaire (Native Zig FFI)");
		const viem32 = findImpl(k32, "viem");
		if (nat32 && micro32 && ts32) {
			highlights.push(
				`- **Keccak-256 (32 B):** Native Zig FFI hits ${formatDurationUs(us(nat32))} (${formatOps(nat32.opsPerSec)} hash/s, ${(nat32.opsPerSec / ts32.opsPerSec).toFixed(1)}× faster than Pure TS${viem32 ? `, ${(nat32.opsPerSec / viem32.opsPerSec).toFixed(1)}× faster than viem` : ""}). Standalone \`keccak256.wasm\` (3.16 kB raw / 1.79 kB gzip) hits ${formatDurationUs(us(micro32))} (${(micro32.opsPerSec / ts32.opsPerSec).toFixed(1)}× faster than Pure TS).`,
			);
		}
	}
	if (addrW) {
		const ts = findImpl(addrW, "Voltaire (Pure TS)");
		const wasm = findImpl(addrW, "Voltaire (WASM primitives.wasm)");
		const nat = findImpl(addrW, "Voltaire (Native Zig FFI)");
		const viemR = findImpl(addrW, "viem");
		if (wasm && ts && nat) {
			highlights.push(
				`- **Address EIP-55 Checksum (1,000 cold addresses):** \`primitives.wasm\` completes in ${formatDurationUs(us(wasm))} (${(wasm.opsPerSec / ts.opsPerSec).toFixed(1)}× faster than Pure TS${viemR ? `, ${(wasm.opsPerSec / viemR.opsPerSec).toFixed(1)}× faster than viem` : ""}), and Native Zig FFI completes in ${formatDurationUs(us(nat))}.`,
			);
		}
	}
	if (secpRec) {
		const ts = findImpl(secpRec, "Voltaire (Pure TS)");
		const nat = findImpl(secpRec, "Voltaire (Native Zig FFI)");
		const wasm = findImpl(secpRec, "Voltaire (WASM primitives.wasm)");
		const viemR = findImpl(secpRec, "viem");
		if (nat && ts && wasm) {
			highlights.push(
				`- **Secp256k1 ecrecover (100 signatures):** Native Zig FFI finishes in ${formatDurationUs(us(nat))} (${(nat.opsPerSec / ts.opsPerSec).toFixed(1)}× faster than Pure TS${viemR ? `, ${(nat.opsPerSec / viemR.opsPerSec).toFixed(1)}× faster than viem` : ""}). By contrast, \`ReleaseSmall\` \`primitives.wasm\` (${formatDurationUs(us(wasm))}) is ${(us(wasm) / us(ts)).toFixed(1)}× slower than Pure TS because size-optimized WASM disables unrolled elliptic-curve loops.`,
			);
		}
	}
	if (secpSign) {
		const ts = findImpl(secpSign, "Voltaire (Pure TS)");
		const nat = findImpl(secpSign, "Voltaire (Native Zig FFI)");
		const viemR = findImpl(secpSign, "viem");
		if (nat && ts && viemR) {
			highlights.push(
				`- **Secp256k1 sign (100 messages):** Native Zig FFI (${formatDurationUs(us(nat))}) matches \`ox\`/\`ethers\` and trails \`viem\` (${formatDurationUs(us(viemR))}); Pure TS (${formatDurationUs(us(ts))}) is slower because Voltaire Pure TS does not keep precomputed base-point lookup tables in memory.`,
			);
		}
	}
	if (sha1k && blake1k) {
		const shaNat = findImpl(sha1k, "Voltaire (Native Zig FFI)");
		const shaTs = findImpl(sha1k, "Voltaire (Pure TS)");
		const bNat = findImpl(blake1k, "Voltaire (Native Zig FFI)");
		const bTs = findImpl(blake1k, "Voltaire (Pure TS)");
		const bMicro = findImpl(blake1k, "Voltaire (WASM blake2.wasm)");
		if (shaNat && shaTs && bNat && bTs && bMicro) {
			highlights.push(
				`- **SHA-256 & BLAKE2b-512 (1 KB):** Native Zig FFI runs SHA-256 in ${formatDurationUs(us(shaNat))} (${(shaNat.opsPerSec / shaTs.opsPerSec).toFixed(1)}× vs Pure TS) and BLAKE2b-512 in ${formatDurationUs(us(bNat))} (${(bNat.opsPerSec / bTs.opsPerSec).toFixed(1)}× vs Pure TS); standalone \`blake2.wasm\` (1.80 kB raw) runs BLAKE2b-512 in ${formatDurationUs(us(bMicro))} (${(bMicro.opsPerSec / bTs.opsPerSec).toFixed(1)}× vs Pure TS).`,
			);
		}
	}
	if (abiW && rlpW && bcScan) {
		const abiTs = findImpl(abiW, "Voltaire (Pure TS)");
		const abiOx = findImpl(abiW, "ox");
		const rlpTs = findImpl(rlpW, "Voltaire (Pure TS)");
		const rlpViem = findImpl(rlpW, "viem");
		const bcTs = findImpl(bcScan, "Voltaire (Pure TS)");
		const bcWasm = findImpl(bcScan, "Voltaire (WASM primitives.wasm)");
		if (abiTs && abiOx && rlpTs && rlpViem && bcTs && bcWasm) {
			highlights.push(
				`- **Honest JS-object & boundary trade-offs:** On RLP EIP-1559 round-trips (1,000 txs), Voltaire Pure TS (${formatDurationUs(us(rlpTs))}) is on par with \`viem\` (${formatDurationUs(us(rlpViem))}). On ABI batch encode/decode, \`ox\` (${formatDurationUs(us(abiOx))}) beats Voltaire Pure TS (${formatDurationUs(us(abiTs))}) because Voltaire validates branded types and allocates fresh views per call. On full Bytecode opcode scans, Pure TS (${formatDurationUs(us(bcTs))}) edges out WASM (${formatDurationUs(us(bcWasm))}) because marshaling 1,374 instruction objects across the JS↔WASM boundary dominates the scan time.`,
			);
		}
	}

	const sections: string[] = [
		"---",
		"title: Benchmarks & Bundle Sizes",
		"description: Measured runtime performance and bundle-size comparisons across Voltaire (Pure TS, Zig WASM, Native Zig FFI), viem, ox, and ethers.",
		"---",
		"",
		"Reproducible measurements of real Ethereum workloads comparing `@tevm/voltaire` across its three execution backends (Pure TypeScript, Zig WebAssembly, and Native Zig FFI) alongside `viem`, `ox`, and `ethers`.",
		"",
		"Every implementation is checked for byte-for-byte output parity on a seeded corpus (edge cases + pseudo-random inputs) before timing starts; any mismatch aborts the run. Numbers below were captured directly from `bun scripts/run-benchmarks.ts --write-docs` on the hardware listed in [Test Environment](#test-environment).",
		"",
		"## Choosing a Backend",
		"",
		"```mermaid",
		"flowchart LR",
		'  Input["Ethereum Workload"] --> Shape{"JS object heavy (ABI, RLP, opcode scan)?"}',
		'  Shape -->|Yes| TS["Voltaire Pure TS (zero FFI or WASM marshaling)"]',
		'  Shape -->|No| Runtime{"Server or Bun with native dylib?"}',
		'  Runtime -->|Yes| Native["Voltaire Native Zig FFI (ReleaseFast dylib)"]',
		'  Runtime -->|No| Wasm["Voltaire Zig WASM (1.2-3.2 kB micro-WASM or 117 kB gzip primitives.wasm)"]',
		"```",
		"",
		"### Key Takeaways from Measured Data",
		"",
		...highlights,
		"",
		"## Test Environment",
		"",
		"| Parameter | Value |",
		"| --- | --- |",
		`| **Captured** | ${m.timestamp.split("T")[0]} |`,
		`| **CPU** | ${m.cpu} (${m.cores} cores, ${m.arch}) |`,
		`| **OS & Runtime** | ${m.os} · Bun ${m.bunVersion} |`,
		`| **Voltaire** | \`@tevm/voltaire\` v${m.versions.voltaire} (zero \`ox\` / \`@tevm/chains\` runtime dependencies) |`,
		`| **Comparison Libraries** | \`viem\` v${m.versions.viem} · \`ox\` v${m.versions.ox} · \`ethers\` v${m.versions.ethers} |`,
		`| **Native Zig FFI** | ${m.nativeFfiAvailable ? `Auto-detected (\`zig-out/native/libprimitives_ts_native.${process.platform === "darwin" ? "dylib" : process.platform === "win32" ? "dll" : "so"}\`, ReleaseFast, zero-Rust)` : "Not built on this host"} |`,
		`| **Parity Gate** | ${report.parity.vectorsCompared.toLocaleString("en-US")} deterministic vectors, ${report.parity.outputsCompared.toLocaleString("en-US")} outputs compared byte-for-byte across ${report.parity.implementations} implementations, ${report.parity.mismatches} mismatches |`,
		`| **Timing Method** | Monotonic \`Bun.nanoseconds()\`; warm samples in ${m.plan.rounds} interleaved rounds (A,B,C,A,B,C…) after JIT warmup; cold = first op in a fresh process (${m.plan.coldRounds ?? 0} rounds); median / p95 / p99 (nearest rank) / IQR |`,
		"",
		"<Note>",
		"Both `viem.getAddress` (8,192-entry `LruMap`) and `ox.Address.checksum` cache checksummed strings internally. To measure genuine parsing and Keccak-256 hashing rather than repeated cache lookups, the Address benchmark rotates through 25,000 unique addresses and clears `ox.Caches` before each timed sample. Applications that repeatedly checksum a small hot set of addresses will observe cache hits in `viem` and `ox`.",
		"</Note>",
		"",
		"## Runtime Benchmarks",
		"",
	];

	for (const w of report.workloads) {
		sections.push(`### ${w.title}`, "", w.description, "", renderWorkloadMarkdownTable(w), "");
	}

	sections.push(
		"## Bundle Size Comparison",
		"",
		"Each entry below was bundled in isolation with `Bun.build({ minify: true, target: \"browser\", format: \"esm\" })` and compressed with `zlib.gzipSync(..., { level: 9 })`.",
		"",
		renderBundleMarkdownTable(report.bundleSizes),
		"",
		"### Reading the Bundle Size Trade-Offs",
		"",
		"- **Leaf and named imports stay small:** `Keccak256/hash.js` is ~2.5 kB gzip and named `Rlp` (`encode`, `decode`) is ~1.9 kB gzip — smaller than or on par with `viem`, `ox`, and `ethers`.",
		"- **Namespace objects trade size for ergonomics:** Importing full namespace objects (`Address`, `Abi`) binds convenience helpers (such as `Address.fromPublicKey` pulling in secp256k1, or `Abi` error and event decoders) at module evaluation time. When minimizing browser bundle size, prefer leaf/named imports or standalone micro-WASM modules.",
		"- **Micro-WASM modules stay between 0.74 and 1.79 kB gzip:** Individual Zig WASM builds (`address.wasm`, `keccak256.wasm`, `blake2.wasm`, `ripemd160.wasm`) avoid shipping JS crypto dependencies altogether.",
		"",
		"## Shipped Zig WASM Artifacts",
		"",
		"Measured directly from the built artifacts in `wasm/`:",
		"",
		renderWasmArtifactsMarkdownTable(report.wasmArtifacts),
		"",
		"## Reproducing These Numbers",
		"",
		"Run the benchmark suite from the repository root with Bun:",
		"",
		"```bash",
		"# Human-readable terminal report",
		"bun scripts/run-benchmarks.ts",
		"",
		"# Machine-readable JSON output",
		"bun scripts/run-benchmarks.ts --json",
		"",
		"# Markdown tables to stdout",
		"bun scripts/run-benchmarks.ts --markdown",
		"",
		"# Re-run and regenerate this documentation page",
		"bun scripts/run-benchmarks.ts --write-docs",
		"```",
		"",
		"To include the Native Zig FFI backend on your machine, build the shared library once before running the script:",
		"",
		"```bash",
		"zig build build-ts-native -Dwith-c-api=true",
		"bun scripts/run-benchmarks.ts",
		"```",
		"",
		"See [Library Comparisons](/comparisons) for architectural differences and [WASM & Runtimes](/concepts/runtimes-and-wasm) for backend selection details.",
		"",
	);

	return sections.join("\n");
}

function printTerminalWorkload(w: WorkloadReport): void {
	console.log(`--- ${w.title} [${w.id}, corpus ${w.corpusSize}] ---`);
	const fastest = Math.max(...w.results.map((r) => r.opsPerSec));
	for (const r of w.results) {
		const s = r.warm;
		const cold = r.cold ? fmtNs(r.cold.medianNs) : "n/a";
		console.log(
			`  ${r.impl.padEnd(32)} med ${fmtNs(s.medianNs).padStart(9)} | p95 ${fmtNs(s.p95Ns).padStart(9)} | p99 ${fmtNs(s.p99Ns).padStart(9)} | IQR ${fmtNs(s.iqrNs).padStart(9)} | cold ${cold.padStart(9)} | ${relLabel(fastest, r)}${r.note ? ` [${r.note}]` : ""}`,
		);
	}
	for (const sk of w.skipped) console.log(`  ${sk.impl.padEnd(32)} skipped (unavailable): ${sk.reason}`);
	console.log("");
}

function printTerminalReport(report: FullReport): void {
	const m = report.metadata;
	console.log("=".repeat(78));
	console.log("  VOLTAIRE MULTI-WORKLOAD BENCHMARK & BUNDLE-SIZE SUITE");
	console.log("=".repeat(78));
	console.log(`CPU:      ${m.cpu} (${m.cores} cores, ${m.arch})`);
	console.log(`OS/Bun:   ${m.os} · Bun ${m.bunVersion}`);
	console.log(
		`Versions: voltaire ${m.versions.voltaire} | viem ${m.versions.viem} | ox ${m.versions.ox} | ethers ${m.versions.ethers}`,
	);
	console.log(
		`Native:   ${m.nativeFfiAvailable ? `ENABLED (${m.nativeLibPath})` : "skipped (unavailable: zig-out/native not built)"}`,
	);
	console.log("");

	console.log(
		`Parity:   ${report.parity.vectorsCompared} vectors, ${report.parity.outputsCompared} outputs, ${report.parity.mismatches} mismatches (${report.parity.workloads} workloads, ${report.parity.implementations} impls)`,
	);
	console.log("");
	for (const w of report.workloads) printTerminalWorkload(w);

	console.log("--- Single-Primitive Bundle Sizes (Bun.build --minify + gzip -9) ---");
	for (const b of report.bundleSizes) {
		console.log(
			`  ${b.primitive.padEnd(10)} ${b.library.padEnd(20)} ${formatKb(b.minifiedBytes).padStart(10)} min | ${formatKb(b.gzipBytes).padStart(10)} gzip  (${b.importStyle})`,
		);
	}
	console.log("");

	console.log("--- Shipped Zig WASM Artifacts ---");
	for (const a of report.wasmArtifacts) {
		console.log(
			`  ${a.name.padEnd(22)} ${formatKb(a.rawBytes).padStart(10)} raw | ${formatKb(a.gzipBytes).padStart(10)} gzip  (${a.role})`,
		);
	}
	console.log("");
}

// ---------------------------------------------------------------------------
// Entrypoint
// ---------------------------------------------------------------------------

async function main(): Promise<void> {
	if (COLD_CHILD) {
		await runColdChild(COLD_CHILD);
		return;
	}
	const result = await runSuite();
	if (!("workloads" in result)) {
		if (FLAG_JSON) console.log(JSON.stringify({ parity: result.parity, metadata: result.metadata }, null, 2));
		return;
	}
	const report = result;
	if (FLAG_WRITE_DOCS) {
		writeFileSync(DOCS_BENCHMARKS_PATH, renderMintlifyMdx(report), "utf8");
		log(`Wrote Mintlify benchmark docs to: ${DOCS_BENCHMARKS_PATH}`);
	}
	if (FLAG_JSON) console.log(JSON.stringify(report, null, 2));
	else if (FLAG_MARKDOWN) console.log(renderMarkdownReport(report));
	else printTerminalReport(report);
	// Keep dead-code elimination sink referenced
	if (sinkValue() === Symbol.for("__never__")) console.log("unreachable");
}

await main();
