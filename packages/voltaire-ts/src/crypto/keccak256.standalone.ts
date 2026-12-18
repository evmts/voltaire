import type { HashType } from "../primitives/Hash/index.js";
import { parseHexByte } from "../primitives/Hex/parseHexByte.js";
import {
	createScratch,
	type Scratch,
	scratchAlloc,
} from "../wasm-loader/scratch.js";

const textEncoder = new TextEncoder();

interface StandaloneKeccakExports {
	keccak256Hash: (
		inputPtr: number,
		inputLen: number,
		outputPtr: number,
	) => void;
	memory?: WebAssembly.Memory;
}

let wasmInstance: WebAssembly.Instance | null = null;
let wasmMemory: WebAssembly.Memory | null = null;
let scratch: Scratch | null = null;
let memoryOffset = 0;

async function readStandaloneWasmBytes(wasmUrl: URL): Promise<ArrayBuffer> {
	if (wasmUrl.protocol === "file:") {
		try {
			const { readFile } = await import("node:fs/promises");
			const buf = await readFile(wasmUrl);
			return buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength);
		} catch {
			// Fall through to fetch in non-Node runtimes
		}
	}
	const response = await fetch(wasmUrl);
	if (!response.ok) {
		throw new Error(
			`Failed to fetch keccak256.wasm: ${response.status} ${response.statusText}`,
		);
	}
	return await response.arrayBuffer();
}

/**
 * Initialize standalone keccak256 WASM module
 */
export async function init(): Promise<void> {
	if (wasmInstance) return;

	const wasmPath = new URL("../../wasm/crypto/keccak256.wasm", import.meta.url);
	const importedMemory = new WebAssembly.Memory({ initial: 2 });
	const bytes = await readStandaloneWasmBytes(wasmPath);

	const { instance } = await WebAssembly.instantiate(bytes, {
		env: { memory: importedMemory },
	});

	const exports = instance.exports as unknown as StandaloneKeccakExports;
	const activeMemory =
		exports.memory instanceof WebAssembly.Memory
			? exports.memory
			: importedMemory;

	wasmInstance = instance;
	wasmMemory = activeMemory;
	scratch = createScratch(activeMemory);
	memoryOffset = scratch.base;
}

/**
 * Allocate memory in WASM scratch region (above module stack/static data)
 */
function alloc(size: number): number {
	if (!scratch) throw new Error("WASM not initialized");
	const { ptr, next } = scratchAlloc(scratch, memoryOffset, size);
	memoryOffset = next;
	return ptr;
}

/**
 * Hash bytes using standalone keccak256 WASM
 */
export function hash(data: Uint8Array): HashType {
	if (!wasmInstance || !wasmMemory || !scratch) {
		throw new Error("WASM not initialized. Call init() first.");
	}

	const exports = wasmInstance.exports as unknown as StandaloneKeccakExports;
	const savedOffset = memoryOffset;
	try {
		const inputPtr = alloc(data.length);
		const outputPtr = alloc(32);

		// Re-read wasmMemory.buffer after alloc() in case memory grew
		const memView = new Uint8Array(wasmMemory.buffer);
		memView.set(data, inputPtr);

		exports.keccak256Hash(inputPtr, data.length, outputPtr);

		const result = new Uint8Array(32);
		result.set(
			new Uint8Array(wasmMemory.buffer).subarray(outputPtr, outputPtr + 32),
		);
		return result as HashType;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Hash UTF-8 string
 */
export function hashString(str: string): HashType {
	return hash(textEncoder.encode(str));
}

/**
 * Hash hex string
 */
export function hashHex(hex: string): HashType {
	const cleanHex = hex.startsWith("0x") ? hex.slice(2) : hex;
	if (cleanHex.length % 2 !== 0) {
		throw new Error(
			`Invalid hex string length: expected even length, got ${cleanHex.length}`,
		);
	}
	const bytes = new Uint8Array(cleanHex.length / 2);
	for (let i = 0; i < cleanHex.length; i += 2) {
		bytes[i / 2] = parseHexByte(cleanHex, i);
	}
	return hash(bytes);
}

/**
 * Check if WASM is initialized
 */
export function isReady(): boolean {
	return wasmInstance !== null;
}

// Namespace export
export const Keccak256Standalone = {
	hash,
	hashString,
	hashHex,
	init,
	isReady,
};
