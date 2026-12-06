/**
 * Implementation environment loader. Loads only the requested implementation
 * families so cold-phase child processes measure a fresh module state for the
 * implementation under test. Anything that cannot load is recorded in
 * `missing` with a reason and surfaces as `skipped (unavailable)`.
 */

import { existsSync, readFileSync } from "node:fs";
import { platform } from "node:os";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import * as WasmLoader from "../../packages/voltaire-ts/src/wasm-loader/loader.ts";
import type { ImplKey } from "./types.ts";

type NativeModule = typeof import("../../packages/voltaire-ts/src/native/index.ts");
type HashFn = (data: Uint8Array) => Uint8Array;

export const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
export const VOLTAIRE_NM = resolve(ROOT, "packages/voltaire-ts/node_modules");
export const ALL_KEYS: readonly ImplKey[] = ["ts", "wasm", "wasm-micro", "native", "viem", "ox", "ethers"];

export interface Env {
	keys: ReadonlySet<ImplKey>;
	missing: Partial<Record<ImplKey, string>>;
	wasmDir: string | null;
	nativeLibPath: string | null;
	wasm: typeof WasmLoader | null;
	microKeccak256: HashFn | null;
	microBlake2b: HashFn | null;
	native: NativeModule | null;
	// Third-party modules are loaded from packages/voltaire-ts/node_modules by path (untyped).
	viem: Awaited<ReturnType<typeof importPath>> | null;
	viemAccounts: Awaited<ReturnType<typeof importPath>> | null;
	ox: Awaited<ReturnType<typeof importPath>> | null;
	ethers: Awaited<ReturnType<typeof importPath>> | null;
}

function importPath(rel: string) {
	return import(resolve(VOLTAIRE_NM, rel));
}

/** Fresh `zig build` output (`wasm/`) wins over the committed artifacts in packages/voltaire-zig/wasm. */
export function resolveWasmDir(): string | null {
	for (const dir of [resolve(ROOT, "wasm"), resolve(ROOT, "packages/voltaire-zig/wasm")]) {
		if (existsSync(resolve(dir, "primitives.wasm"))) return dir;
	}
	return null;
}

export function detectNativeLib(): string | null {
	const ext = platform() === "darwin" ? "dylib" : platform() === "win32" ? "dll" : "so";
	for (const p of [
		resolve(ROOT, `zig-out/native/libprimitives_ts_native.${ext}`),
		resolve(ROOT, `packages/voltaire-ts/zig-out/native/libprimitives_ts_native.${ext}`),
	]) {
		if (existsSync(p)) return p;
	}
	return null;
}

/** Standalone micro-WASM hash: input at scratch+inOff, digest at scratch (dedicated grown page). */
function loadMicroHash(path: string, exportName: string, outLen: number, inOff: number): HashFn {
	const inst = new WebAssembly.Instance(new WebAssembly.Module(readFileSync(path)), {});
	const memory = inst.exports.memory as WebAssembly.Memory;
	const fn = inst.exports[exportName] as (...args: number[]) => void;
	const base = memory.buffer.byteLength;
	memory.grow(2);
	const view = new Uint8Array(memory.buffer);
	const limit = 2 * 65536 - inOff;
	return (data: Uint8Array): Uint8Array => {
		if (data.length > limit) throw new Error(`micro-WASM input ${data.length} B exceeds ${limit} B scratch`);
		view.set(data, base + inOff);
		if (outLen === 64) fn(base + inOff, data.length, base, 64);
		else fn(base + inOff, data.length, base);
		return view.slice(base, base + outLen);
	};
}

async function loadWasm(env: Env): Promise<void> {
	if (!env.wasmDir) {
		env.missing.wasm = "primitives.wasm not found in wasm/ or packages/voltaire-zig/wasm/";
		return;
	}
	const buf = readFileSync(resolve(env.wasmDir, "primitives.wasm"));
	await WasmLoader.loadWasm(buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength));
	env.wasm = WasmLoader;
}

function loadMicro(env: Env): void {
	const k = env.wasmDir ? resolve(env.wasmDir, "crypto/keccak256.wasm") : "";
	const b = env.wasmDir ? resolve(env.wasmDir, "crypto/blake2.wasm") : "";
	if (k && existsSync(k)) env.microKeccak256 = loadMicroHash(k, "keccak256Hash", 32, 128);
	if (b && existsSync(b)) env.microBlake2b = loadMicroHash(b, "blake2Hash", 64, 128);
	if (!env.microKeccak256 && !env.microBlake2b) env.missing["wasm-micro"] = "wasm/crypto/{keccak256,blake2}.wasm not found";
}

async function loadNative(env: Env): Promise<void> {
	if (!env.nativeLibPath) {
		env.missing.native = "libprimitives_ts_native not built (zig build build-ts-native -Dwith-c-api=true)";
		return;
	}
	try {
		const mod = await import("../../packages/voltaire-ts/src/native/index.ts");
		if (mod.Keccak256.hash(new Uint8Array([1, 2, 3])).length !== 32) throw new Error("probe returned wrong length");
		env.native = mod;
	} catch (e) {
		env.missing.native = `native load failed: ${e instanceof Error ? e.message : String(e)}`;
	}
}

async function loadThirdParty(env: Env, key: "viem" | "ox" | "ethers"): Promise<void> {
	const rel = { viem: "viem/_esm/index.js", ox: "ox/dist/index.js", ethers: "ethers/lib.esm/index.js" }[key];
	try {
		env[key] = await importPath(rel);
		if (key === "viem") env.viemAccounts = await importPath("viem/_esm/accounts/index.js");
	} catch (e) {
		env.missing[key] = `${rel} not importable: ${e instanceof Error ? e.message : String(e)}`;
	}
}

export async function loadEnv(keys: readonly ImplKey[] = ALL_KEYS): Promise<Env> {
	const env: Env = {
		keys: new Set(keys),
		missing: {},
		wasmDir: resolveWasmDir(),
		nativeLibPath: detectNativeLib(),
		wasm: null,
		microKeccak256: null,
		microBlake2b: null,
		native: null,
		viem: null,
		viemAccounts: null,
		ox: null,
		ethers: null,
	};
	if (env.keys.has("wasm")) await loadWasm(env);
	if (env.keys.has("wasm-micro")) loadMicro(env);
	if (env.keys.has("native")) await loadNative(env);
	for (const k of ["viem", "ox", "ethers"] as const) if (env.keys.has(k)) await loadThirdParty(env, k);
	return env;
}
