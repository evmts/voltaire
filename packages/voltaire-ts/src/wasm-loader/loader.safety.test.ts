import { readFile } from "node:fs/promises";
import { blake2b as nobleBlake2b } from "@noble/hashes/blake2.js";
import { beforeAll, describe, expect, it } from "vitest";
import {
	accessListGasCost,
	accessListGasSavings,
	accessListIncludesAddress,
	accessListIncludesStorageKey,
	blake2b,
	blake2Hash,
	blobFromData,
	blobToData,
	bytecodeGetNextPc,
	ed25519KeypairFromSeed,
	ed25519Sign,
	ed25519Verify,
	getExports,
	keccak256,
	loadWasm,
	p256DerivePublicKey,
	p256Ecdh,
	resetMemory,
	secp256k1Sign,
	x25519Scalarmult,
} from "./loader.js";

const WASM_PATH = new URL("../../wasm/primitives.wasm", import.meta.url);
const BLAKE2_WASM_PATH = new URL(
	"../../wasm/crypto/blake2.wasm",
	import.meta.url,
);

async function bytesOf(url: URL): Promise<ArrayBuffer> {
	const file = await readFile(url);
	return file.buffer.slice(file.byteOffset, file.byteOffset + file.byteLength);
}

describe("WASM loader memory safety", () => {
	beforeAll(async () => {
		await loadWasm(WASM_PATH, true);
	});

	it("does not overwrite module static data with a large scratch buffer", () => {
		const small = new Uint8Array([1, 2, 3]);
		const expected = keccak256(small);
		// The old allocator started at 64 KiB; 20 MiB of input ran across the
		// module's static data at 16 MiB and corrupted it.
		const big = new Uint8Array(20 * 1024 * 1024).fill(0xff);
		expect(blake2b(big)).toEqual(nobleBlake2b(big));
		resetMemory();
		expect(keccak256(small)).toEqual(expected);
		expect(blake2b(small)).toEqual(nobleBlake2b(small));
	});
});

describe("loadWasm ArrayBuffer identity", () => {
	it("reloads when given a different ArrayBuffer", async () => {
		const first = await bytesOf(WASM_PATH);
		const second = await bytesOf(BLAKE2_WASM_PATH);
		await loadWasm(first, true);
		const exportsA = getExports();
		expect(typeof exportsA.primitives_keccak256).toBe("function");

		await loadWasm(second);
		const exportsB = getExports();
		expect(exportsB).not.toBe(exportsA);
		expect(typeof exportsB.blake2Hash).toBe("function");
	});

	it("reuses the instance for the same ArrayBuffer object", async () => {
		const buffer = await bytesOf(WASM_PATH);
		await loadWasm(buffer, true);
		const a = getExports();
		await loadWasm(buffer);
		expect(getExports()).toBe(a);
	});

	it("reloads when switching from an ArrayBuffer back to a path", async () => {
		await loadWasm(await bytesOf(BLAKE2_WASM_PATH), true);
		const a = getExports();
		await loadWasm(WASM_PATH);
		expect(getExports()).not.toBe(a);
	});
});

describe("blake2Hash output length", () => {
	beforeAll(async () => {
		await loadWasm(BLAKE2_WASM_PATH, true);
	});

	it("passes the output length through and slices the digest", () => {
		const data = new TextEncoder().encode("voltaire");
		for (const len of [1, 20, 32, 48, 64]) {
			expect(blake2Hash(data, len)).toEqual(nobleBlake2b(data, { dkLen: len }));
		}
	});

	it.each([0, 65, -1, 1.5, Number.NaN])("rejects output length %s", (len) => {
		expect(() => blake2Hash(new Uint8Array([1]), len)).toThrow(/output length/);
	});
});

describe("P256 input lengths", () => {
	beforeAll(async () => {
		await loadWasm(WASM_PATH, true);
	});

	it("p256DerivePublicKey rejects a non-32-byte private key", () => {
		expect(() => p256DerivePublicKey(new Uint8Array(31))).toThrow(
			"P256 private key must be 32 bytes, got 31",
		);
		expect(() => p256DerivePublicKey(new Uint8Array(33))).toThrow(
			"P256 private key must be 32 bytes, got 33",
		);
	});

	it("p256Ecdh rejects wrong private and public key lengths", () => {
		expect(() => p256Ecdh(new Uint8Array(16), new Uint8Array(64))).toThrow(
			"P256 private key must be 32 bytes, got 16",
		);
		expect(() => p256Ecdh(new Uint8Array(32), new Uint8Array(65))).toThrow(
			"P256 public key must be 64 bytes, got 65",
		);
	});
});

describe("WASM FFI export manifest & ABI correctness", () => {
	beforeAll(async () => {
		await loadWasm(WASM_PATH, true);
	});

	it("every non-optional exports.* call in loader.ts exists in primitives.wasm", async () => {
		const [wasmBuf, loaderSrc] = await Promise.all([
			bytesOf(WASM_PATH),
			readFile(new URL("./loader.ts", import.meta.url), "utf8"),
		]);
		const mod = new WebAssembly.Module(wasmBuf);
		const exported = new Set(
			WebAssembly.Module.exports(mod).map((e) => e.name),
		);
		const called = new Set(
			[...loaderSrc.matchAll(/exports\.([A-Za-z0-9_]+)\s*\(/g)].map(
				(m) => m[1] ?? "",
			),
		);
		// ed25519KeypairFromSeed is guarded with typeof === "function" fallback
		called.delete("ed25519KeypairFromSeed");
		const missing = [...called].filter((name) => !exported.has(name));
		expect(missing).toEqual([]);
	});

	it("blobToData reads 32-bit wasm32 usize cleanly even after dirtying scratch", () => {
		// Dirty scratch with 0xff bytes so any upper-32-bit read would blow up
		keccak256(new Uint8Array(300_000).fill(0xff));
		const payload = new TextEncoder().encode("eip-4844-blob-roundtrip");
		const blob = blobFromData(payload);
		expect(blobToData(blob)).toEqual(payload);
		expect(() => blobToData(new Uint8Array(100))).toThrow(
			"Blob must be 131072 bytes, got 100",
		);
	});

	it("bytecodeGetNextPc returns JS number (not bigint)", () => {
		const code = new Uint8Array([0x60, 0x01, 0x60, 0x02, 0x01]); // PUSH1 1 PUSH1 2 ADD
		const next = bytecodeGetNextPc(code, 0);
		expect(typeof next).toBe("number");
		expect(next).toBe(2);
		expect(bytecodeGetNextPc(code, 4)).toBe(5);
		expect(bytecodeGetNextPc(code, 5)).toBeUndefined();
	});

	it("accessListGasCost/Savings/Includes work via struct ABI without missing-symbol crashes", () => {
		const addr = new Uint8Array(20).fill(0x11);
		const otherAddr = new Uint8Array(20).fill(0x22);
		const key = new Uint8Array(32).fill(0x33);
		const otherKey = new Uint8Array(32).fill(0x44);
		const list = [{ address: addr, storageKeys: [key] }];

		expect(accessListGasCost(list)).toBe(2400n + 1900n);
		expect(accessListGasCost([])).toBe(0n);
		expect(accessListGasSavings(list)).toBe(400n);
		expect(accessListIncludesAddress(list, addr)).toBe(true);
		expect(accessListIncludesAddress(list, otherAddr)).toBe(false);
		expect(accessListIncludesStorageKey(list, addr, key)).toBe(true);
		expect(accessListIncludesStorageKey(list, addr, otherKey)).toBe(false);
	});

	it("ed25519KeypairFromSeed produces a working keypair compatible with ed25519Sign/Verify", () => {
		const seed = new Uint8Array(32).fill(0x2a);
		const { secretKey, publicKey } = ed25519KeypairFromSeed(seed);
		expect(secretKey.length).toBe(64);
		expect(publicKey.length).toBe(32);
		const msg = new TextEncoder().encode("ed25519-wasm-manifest");
		const sig = ed25519Sign(msg, secretKey);
		expect(ed25519Verify(msg, sig, publicKey)).toBe(true);
	});

	it("fixed-size crypto wrappers reject wrong input lengths before scratch write", () => {
		expect(() => secp256k1Sign(new Uint8Array(31), new Uint8Array(32))).toThrow(
			"Message hash must be 32 bytes, got 31",
		);
		expect(() =>
			x25519Scalarmult(new Uint8Array(32), new Uint8Array(16)),
		).toThrow("X25519 public key must be 32 bytes, got 16");
		expect(() => ed25519Sign(new Uint8Array([1]), new Uint8Array(32))).toThrow(
			"Ed25519 secret key must be 64 bytes, got 32",
		);
	});
});
