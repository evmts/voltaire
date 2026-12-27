/**
 * WebAssembly module loader for Ethereum primitives.
 * Handles WASM instantiation, memory management, and exports wrapping.
 *
 * @see https://voltaire.tevm.sh/getting-started for documentation
 * @since 0.0.0
 */

import { ed25519 } from "@noble/curves/ed25519.js";
import type { Secp256k1PublicKeyType } from "../crypto/Secp256k1/Secp256k1PublicKeyType.js";
import type { AddressType as BrandedAddress } from "../primitives/Address/AddressType.js";
import type { HashType } from "../primitives/Hash/HashType.js";
import type { PrivateKeyType } from "../primitives/PrivateKey/PrivateKeyType.js";
import { createScratch, type Scratch, scratchAlloc } from "./scratch.js";
import type { WasiImports, WasmExports } from "./types.js";
import { ErrorCode } from "./types.js";

/**
 * Accepted input sources for WASM instantiation.
 */
export type WasmInput = string | URL | Uint8Array | ArrayBuffer;

/**
 * Thrown when a synchronous WASM call runs before WASM has been initialized
 * in an environment without synchronous filesystem access (e.g. browsers).
 */
export class WasmNotInitializedError extends Error {
	readonly _tag = "WasmNotInitializedError" as const;
	constructor(
		message = "Call await initWasm() before calling WASM methods in browser environments",
	) {
		super(message);
		this.name = "WasmNotInitializedError";
	}
}

interface NodeFsSync {
	readFileSync: (path: string | URL) => Uint8Array;
}

interface NodeCryptoSync {
	randomFillSync: (buffer: Uint8Array) => Uint8Array;
}

interface ProcessWithBuiltin {
	getBuiltinModule?: (id: string) => unknown;
}

let wasmInstance: WebAssembly.Instance | null = null;
let wasmMemory: WebAssembly.Memory | null = null;
let wasmExports: WasmExports | null = null;
let scratch: Scratch | null = null; // JS-owned region above module memory
let memoryOffset = 0; // Bump pointer inside `scratch`
let loadedWasmPath: string | null = null; // Track loaded WASM file or URL
let loadedWasmBuffer: ArrayBuffer | Uint8Array | null = null; // Track loaded buffer by identity
let pendingLoad: Promise<void> | null = null;
const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder();

/**
 * Default URL for the unified primitives.wasm module.
 * Resolves to src/wasm-loader/primitives.wasm in dev; tsup rewrites
 * `wasm-loader/primitives.wasm` to the shipped dist/wasm/primitives.wasm.
 */
function getDefaultWasmUrl(): URL {
	return new URL("../wasm-loader/primitives.wasm", import.meta.url);
}

function getNodeBuiltin<T>(id: string): T | null {
	const proc = (globalThis as { process?: ProcessWithBuiltin }).process;
	if (typeof proc?.getBuiltinModule !== "function") {
		return null;
	}
	const mod = proc.getBuiltinModule(id);
	return (mod as T | undefined) ?? null;
}

function getNodeFsSync(): NodeFsSync | null {
	const mod = getNodeBuiltin<Partial<NodeFsSync>>("node:fs");
	return mod && typeof mod.readFileSync === "function"
		? (mod as NodeFsSync)
		: null;
}

function toArrayBuffer(bytes: Uint8Array | ArrayBuffer): ArrayBuffer {
	if (bytes instanceof ArrayBuffer) {
		return bytes;
	}
	if (
		bytes.buffer instanceof ArrayBuffer &&
		bytes.byteOffset === 0 &&
		bytes.byteLength === bytes.buffer.byteLength
	) {
		return bytes.buffer;
	}
	const copy = new Uint8Array(bytes.byteLength);
	copy.set(bytes);
	return copy.buffer;
}

function getSourcePathString(source: WasmInput): string | null {
	if (source instanceof URL) return source.href;
	if (typeof source === "string") return source;
	return null;
}

function isSameSource(source: WasmInput): boolean {
	const pathStr = getSourcePathString(source);
	return pathStr === null
		? loadedWasmBuffer === source
		: loadedWasmPath === pathStr;
}

function resetWasmState(): void {
	wasmInstance = null;
	wasmMemory = null;
	wasmExports = null;
	scratch = null;
	memoryOffset = 0;
	loadedWasmPath = null;
	loadedWasmBuffer = null;
	// A new instance has fresh linear memory with no trusted setup loaded.
	kzgInitialized = false;
}

function writeWasiZeroPair(ptrA: number, ptrB: number): number {
	if (!wasmMemory) return -1;
	const mem = new DataView(wasmMemory.buffer);
	mem.setUint32(ptrA, 0, true);
	mem.setUint32(ptrB, 0, true);
	return 0;
}

function wasiFdWrite(
	_fd: number,
	iovs: number,
	iovs_len: number,
	nwritten: number,
): number {
	try {
		if (!wasmMemory) return -1;
		const view = new DataView(wasmMemory.buffer);
		let bytes = 0;
		for (let i = 0; i < iovs_len; i++) {
			bytes += view.getUint32(iovs + i * 8 + 4, true);
		}
		view.setUint32(nwritten, bytes, true);
		return 0;
	} catch {
		return -1;
	}
}

function wasiRandomGet(buf: number, len: number): number {
	if (!wasmMemory) return -1;
	const view = new Uint8Array(wasmMemory.buffer, buf, len);
	if (
		typeof globalThis.crypto !== "undefined" &&
		typeof globalThis.crypto.getRandomValues === "function"
	) {
		globalThis.crypto.getRandomValues(view);
		return 0;
	}
	const nodeCrypto = getNodeBuiltin<Partial<NodeCryptoSync>>("node:crypto");
	if (nodeCrypto && typeof nodeCrypto.randomFillSync === "function") {
		nodeCrypto.randomFillSync(view);
		return 0;
	}
	throw new Error(
		"No secure random source available for WASI random_get. " +
			"Requires globalThis.crypto.getRandomValues or Node.js crypto.",
	);
}

function createWasiImports(): WasiImports {
	const writeZero = (ptr: number): number => {
		if (!wasmMemory) return -1;
		new DataView(wasmMemory.buffer).setUint32(ptr, 0, true);
		return 0;
	};
	return {
		args_get: () => 0,
		args_sizes_get: writeWasiZeroPair,
		environ_get: () => 0,
		environ_sizes_get: writeWasiZeroPair,
		fd_write: wasiFdWrite,
		fd_fdstat_get: () => 0,
		fd_filestat_get: () => 0,
		fd_seek: () => 0,
		fd_close: () => 0,
		fd_read: (_fd, _iovs, _iovsLen, nread) => writeZero(nread),
		fd_pread: (_fd, _iovs, _iovsLen, _offset, nread) => writeZero(nread),
		fd_pwrite: (_fd, _iovs, _iovsLen, _offset, nwritten) => writeZero(nwritten),
		clock_res_get: (_id, resPtr) => {
			if (!wasmMemory) return -1;
			new DataView(wasmMemory.buffer).setBigUint64(resPtr, 1_000_000n, true);
			return 0;
		},
		clock_time_get: (_id, _precision, timePtr) => {
			if (!wasmMemory) return -1;
			if (typeof timePtr === "number") {
				new DataView(wasmMemory.buffer).setBigUint64(
					timePtr,
					BigInt(Date.now()) * 1_000_000n,
					true,
				);
			}
			return 0;
		},
		random_get: wasiRandomGet,
		proc_exit: (code: number): never => {
			throw new Error(`WASI proc_exit(${code})`);
		},
		sched_yield: () => 0,
		poll_oneoff: () => 0,
		path_filestat_get: () => 0,
		path_open: () => 0,
		path_readlink: () => 0,
		fd_prestat_get: () => 0,
		fd_prestat_dir_name: () => 0,
		fd_datasync: () => 0,
		fd_sync: () => 0,
		fd_advise: () => 0,
		fd_allocate: () => 0,
		fd_fdstat_set_flags: () => 0,
		fd_fdstat_set_rights: () => 0,
		fd_filestat_set_size: () => 0,
		fd_filestat_set_times: () => 0,
		fd_readdir: () => 0,
		fd_renumber: () => 0,
		fd_tell: () => 0,
		path_create_directory: () => 0,
		path_filestat_set_times: () => 0,
		path_link: () => 0,
		path_remove_directory: () => 0,
		path_rename: () => 0,
		path_symlink: () => 0,
		path_unlink_file: () => 0,
		sock_accept: () => 52,
		sock_recv: () => 52,
		sock_send: () => 52,
		sock_shutdown: () => 52,
	};
}

type WasmImportObject = NonNullable<
	ConstructorParameters<typeof WebAssembly.Instance>[1]
>;

function createWasmImports(): WasmImportObject {
	return {
		env: {
			// BIP-39 / libwally-core stubs (not implemented in WASM — fail closed)
			bip39_mnemonic_from_bytes: (): number => -1,
			bip39_mnemonic_to_seed: (): number => -1,
			bip39_mnemonic_to_seed512: (): number => -1,
			bip39_mnemonic_validate: (): number => -1,
			bip39_validate_mnemonic: (): number => -1,
			bip32_key_from_seed_alloc: (): number => -1,
			bip32_key_from_parent_path_alloc: (): number => -1,
			bip32_key_free: (): void => {},
			wally_free_string: (): void => {},
			// HD Wallet stubs (not implemented in WASM — fail closed)
			hdwallet_derive_child: (): number => -1,
			hdwallet_derive_path: (): number => -1,
			// KZG (c-kzg-4844) stubs for WASM builds that expect env imports
			load_trusted_setup: (): number => -1,
			load_trusted_setup_file: (): number => -1,
			free_trusted_setup: (): void => {},
			blob_to_kzg_commitment: (): number => -1,
			compute_kzg_proof: (): number => -1,
			compute_blob_kzg_proof: (): number => -1,
			verify_kzg_proof: (): number => -1,
			verify_blob_kzg_proof: (): number => -1,
			verify_blob_kzg_proof_batch: (): number => -1,
		},
		wasi_snapshot_preview1: createWasiImports(),
	};
}

function finalizeWasmInstance(
	instance: WebAssembly.Instance,
	source: WasmInput,
): void {
	const nextExports = instance.exports as unknown as WasmExports;
	const nextMemory = nextExports.memory as WebAssembly.Memory;
	if (!nextMemory) {
		throw new Error("WASM module does not export memory");
	}

	// The module owns all of its initial memory (stack, static data, heap).
	// Reserve JS scratch strictly above it; see scratch.ts.
	const nextScratch = createScratch(nextMemory);
	wasmInstance = instance;
	wasmExports = nextExports;
	wasmMemory = nextMemory;
	scratch = nextScratch;
	memoryOffset = nextScratch.base;
	kzgInitialized = false;

	const pathStr = getSourcePathString(source);
	if (pathStr === null) {
		loadedWasmBuffer = source as ArrayBuffer | Uint8Array;
		loadedWasmPath = null;
	} else {
		loadedWasmPath = pathStr;
		loadedWasmBuffer = null;
	}
}

async function instantiateFromUrlOrPath(
	source: string | URL,
	importObject: WasmImportObject,
): Promise<WebAssembly.Instance> {
	const isFileUrl =
		(source instanceof URL && source.protocol === "file:") ||
		(typeof source === "string" && source.startsWith("file://"));
	const isLocalPath =
		typeof source === "string" &&
		!/^https?:\/\//i.test(source) &&
		getNodeFsSync() !== null;

	if (isFileUrl || isLocalPath) {
		const fs = await import("node:fs/promises");
		const fileTarget =
			typeof source === "string" && source.startsWith("file://")
				? new URL(source)
				: source;
		const fileBuffer = await fs.readFile(fileTarget);
		const wasmModule = await WebAssembly.instantiate(
			toArrayBuffer(fileBuffer),
			importObject,
		);
		return wasmModule.instance;
	}

	const response = await fetch(source);
	if (response.ok === false) {
		throw new Error(
			`Failed to fetch WASM module: ${response.status} ${response.statusText}`,
		);
	}
	if (
		typeof WebAssembly.instantiateStreaming === "function" &&
		response.headers?.get("content-type")?.includes("application/wasm")
	) {
		try {
			const streamed = await WebAssembly.instantiateStreaming(
				response.clone() as unknown as Parameters<
					typeof WebAssembly.instantiateStreaming
				>[0],
				importObject,
			);
			return streamed.instance;
		} catch {
			// Fall through to ArrayBuffer instantiation
		}
	}
	const buffer = await response.arrayBuffer();
	const wasmModule = await WebAssembly.instantiate(buffer, importObject);
	return wasmModule.instance;
}

function readWasmBytesSync(source: WasmInput): ArrayBuffer {
	if (source instanceof ArrayBuffer || source instanceof Uint8Array) {
		return toArrayBuffer(source);
	}
	if (
		(source instanceof URL && source.protocol !== "file:") ||
		(typeof source === "string" && /^https?:\/\//i.test(source))
	) {
		throw new WasmNotInitializedError(
			"Call await initWasm() before calling WASM methods in browser environments",
		);
	}
	const fs = getNodeFsSync();
	if (!fs) {
		throw new WasmNotInitializedError(
			"Call await initWasm() before calling WASM methods in browser environments",
		);
	}
	const target =
		typeof source === "string" && source.startsWith("file://")
			? new URL(source)
			: source;
	return toArrayBuffer(fs.readFileSync(target));
}

/**
 * Error messages for error codes
 */
const ErrorMessages: Record<ErrorCode, string> = {
	[ErrorCode.SUCCESS]: "Success",
	[ErrorCode.INVALID_HEX]: "Invalid hex string",
	[ErrorCode.INVALID_LENGTH]: "Invalid length",
	[ErrorCode.INVALID_CHECKSUM]: "Invalid checksum",
	[ErrorCode.OUT_OF_MEMORY]: "Out of memory",
	[ErrorCode.INVALID_INPUT]: "Invalid input",
	[ErrorCode.INVALID_SIGNATURE]: "Invalid signature",
	[ErrorCode.INVALID_SELECTOR]: "Invalid function selector",
	[ErrorCode.UNSUPPORTED_TYPE]: "Unsupported ABI type",
	[ErrorCode.MAX_LENGTH_EXCEEDED]: "Maximum length exceeded",
	[ErrorCode.ACCESS_LIST_INVALID]: "Invalid access list",
	[ErrorCode.AUTHORIZATION_INVALID]: "Invalid authorization",
	[ErrorCode.KZG_NOT_LOADED]: "KZG trusted setup not loaded",
	[ErrorCode.KZG_INVALID_BLOB]: "Invalid KZG blob",
	[ErrorCode.KZG_INVALID_PROOF]: "Invalid KZG proof",
};

/**
 * Load and instantiate the WASM module asynchronously.
 * Works in browsers (fetch / instantiateStreaming) and Node/Bun (node:fs/promises).
 *
 * @see https://voltaire.tevm.sh/getting-started for documentation
 * @since 0.0.0
 * @param wasmPath - Optional path, URL, Uint8Array, or ArrayBuffer (defaults to primitives.wasm)
 * @param forceReload - Force reload even if already loaded
 * @returns Promise that resolves when WASM is loaded
 * @throws {Error} If WASM module does not export memory or instantiation fails
 */
export async function loadWasm(
	wasmPath?: WasmInput,
	forceReload = false,
): Promise<void> {
	const source = wasmPath ?? getDefaultWasmUrl();
	if (wasmInstance && !forceReload && isSameSource(source)) {
		return;
	}
	if (!forceReload && pendingLoad) {
		await pendingLoad;
		if (wasmInstance && isSameSource(source)) {
			return;
		}
	}

	const loadPromise = (async () => {
		const importObject = createWasmImports();
		const instance =
			source instanceof ArrayBuffer || source instanceof Uint8Array
				? (await WebAssembly.instantiate(toArrayBuffer(source), importObject))
						.instance
				: await instantiateFromUrlOrPath(source, importObject);
		finalizeWasmInstance(instance, source);
	})();

	pendingLoad = loadPromise;
	try {
		await loadPromise;
	} finally {
		if (pendingLoad === loadPromise) {
			pendingLoad = null;
		}
	}
}

/**
 * Load and instantiate the WASM module synchronously.
 * Supported in Node.js and Bun via `process.getBuiltinModule('node:fs')`, or anywhere
 * when passed raw WASM bytes (`Uint8Array` or `ArrayBuffer`).
 *
 * @param wasmPath - Optional path, URL, Uint8Array, or ArrayBuffer (defaults to primitives.wasm)
 * @param forceReload - Force reload even if already loaded
 * @throws {WasmNotInitializedError} In browsers when called without raw WASM bytes
 */
export function loadWasmSync(wasmPath?: WasmInput, forceReload = false): void {
	const source = wasmPath ?? getDefaultWasmUrl();
	if (wasmInstance && !forceReload && isSameSource(source)) {
		return;
	}

	const bytes = readWasmBytesSync(source);
	const mod = new WebAssembly.Module(bytes);
	const instance = new WebAssembly.Instance(mod, createWasmImports());
	finalizeWasmInstance(instance, source);
}

/**
 * Check whether the unified primitives WASM module is currently loaded.
 */
export function isWasmLoaded(): boolean {
	return wasmInstance !== null && wasmExports !== null;
}

/**
 * Unload the currently instantiated WASM module and reset loader state.
 */
export function unloadWasm(): void {
	resetWasmState();
}

/**
 * Ensure the WASM module is initialized.
 * Auto-initializes synchronously in Node/Bun; throws `WasmNotInitializedError`
 * in browsers if `await initWasm()` has not been called.
 */
export function ensureWasmLoaded(): void {
	if (wasmExports) return;
	loadWasmSync();
}

/**
 * Get the WASM exports for direct access if needed.
 *
 * @see https://voltaire.tevm.sh/getting-started for documentation
 * @since 0.0.0
 * @returns WASM exports
 * @throws {Error} If WASM module not loaded
 * @example
 * ```javascript
 * import { loadWasm, getExports } from './wasm-loader/loader.js';
 * await loadWasm('./wasm/primitives.wasm');
 * const exports = getExports();
 * ```
 */
export function getExports(): WasmExports {
	if (!wasmExports) {
		throw new WasmNotInitializedError(
			"WASM module not loaded. Call loadWasm() or loadWasmSync() first.",
		);
	}
	return wasmExports;
}

/**
 * Allocate memory in WASM linear memory (simple bump allocator)
 * @param size - Number of bytes to allocate
 * @returns Pointer to allocated memory
 */
function malloc(size: number): number {
	if (!wasmMemory || !scratch) {
		throw new Error(
			"WASM memory not initialized. Ensure loadWasm() is called before using primitives.",
		);
	}
	const { ptr, next } = scratchAlloc(scratch, memoryOffset, size);
	memoryOffset = next;
	return ptr;
}

/**
 * Reset memory allocator to free allocated memory.
 *
 * @see https://voltaire.tevm.sh/getting-started for documentation
 * @since 0.0.0
 * @returns void
 * @throws {never} Never throws
 * @example
 * ```javascript
 * import { resetMemory } from './wasm-loader/loader.js';
 * resetMemory();
 * ```
 */
export function resetMemory(): void {
	if (scratch) {
		memoryOffset = scratch.base;
	}
}

/**
 * Write bytes to WASM memory
 * @param data - Data to write
 * @param ptr - Pointer to write to
 */
function writeBytes(data: Uint8Array, ptr: number): void {
	if (!wasmMemory) {
		throw new Error("WASM memory not initialized");
	}
	// CRITICAL: Get fresh buffer reference - wasmMemory.buffer may change after grow()
	const memory = new Uint8Array(wasmMemory.buffer);

	// Validate bounds
	if (ptr < 0 || ptr + data.length > memory.length) {
		throw new Error(
			`Write out of bounds: ptr=${ptr}, data.length=${data.length}, memory.length=${memory.length}`,
		);
	}

	memory.set(data, ptr);
}

/**
 * Zero a scratch memory slice before rewinding `memoryOffset` (for secret keys/seeds/shared secrets).
 */
function zeroScratch(start: number, end: number): void {
	if (!wasmMemory || end <= start) return;
	const mem = new Uint8Array(wasmMemory.buffer);
	const clampedEnd = Math.min(end, mem.length);
	if (start >= 0 && clampedEnd > start) {
		mem.fill(0, start, clampedEnd);
	}
}

/**
 * Read bytes from WASM memory
 * @param ptr - Pointer to read from
 * @param length - Number of bytes to read
 * @returns Data read from memory
 */
function readBytes(ptr: number, length: number): Uint8Array {
	if (!wasmMemory) {
		throw new Error("WASM memory not initialized");
	}
	// CRITICAL: Get fresh buffer reference - wasmMemory.buffer may change after grow()
	const memory = new Uint8Array(wasmMemory.buffer);

	// Validate bounds
	if (ptr < 0 || length < 0 || ptr + length > memory.length) {
		throw new Error(
			`Read out of bounds: ptr=${ptr}, length=${length}, memory.length=${memory.length}`,
		);
	}

	return memory.slice(ptr, ptr + length);
}

/**
 * Write null-terminated string to WASM memory
 * @param str - String to write
 * @returns Pointer to string in WASM memory
 */
function writeString(str: string): number {
	const bytes = textEncoder.encode(`${str}\0`); // Null-terminated
	const ptr = malloc(bytes.length);
	writeBytes(bytes, ptr);
	return ptr;
}

/**
 * Read fixed-length string from WASM memory (no null terminator required)
 * @param ptr - Pointer to string
 * @param length - Length of string
 * @returns String read from memory
 */
function readFixedString(ptr: number, length: number): string {
	if (!wasmMemory) {
		throw new Error("WASM memory not initialized");
	}
	// CRITICAL: Get fresh buffer reference - wasmMemory.buffer may change after grow()
	const memory = new Uint8Array(wasmMemory.buffer);

	// Validate bounds
	if (ptr < 0 || length < 0 || ptr + length > memory.length) {
		throw new Error(
			`Read string out of bounds: ptr=${ptr}, length=${length}, memory.length=${memory.length}`,
		);
	}

	return textDecoder.decode(memory.subarray(ptr, ptr + length));
}

/**
 * Check result code and throw error if not success
 * @param code - Result code
 * @throws Error if code is not SUCCESS
 */
function checkResult(code: number): void {
	if (code !== ErrorCode.SUCCESS) {
		const message =
			ErrorMessages[code as ErrorCode] || `Unknown error (code: ${code})`;
		throw new Error(message);
	}
}

// ============================================================================
// Address API
// ============================================================================

/**
 * Create address from hex string.
 *
 * @see https://voltaire.tevm.sh/primitives/address for documentation
 * @since 0.0.0
 * @param hex - Hex string (with or without 0x prefix)
 * @returns 20-byte address
 * @throws {Error} If hex string is invalid or wrong length
 * @example
 * ```javascript
 * import { addressFromHex } from './wasm-loader/loader.js';
 * const address = addressFromHex('0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb');
 * ```
 */
export function addressFromHex(hex: string): BrandedAddress {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hexPtr = writeString(hex);
		const outPtr = malloc(20);

		const result = exports.primitives_address_from_hex(hexPtr, outPtr);
		checkResult(result);
		return readBytes(outPtr, 20) as BrandedAddress;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Convert address to hex string.
 *
 * @see https://voltaire.tevm.sh/primitives/address for documentation
 * @since 0.0.0
 * @param address - 20-byte address (BrandedAddress guarantees correctness)
 * @returns Hex string with 0x prefix
 * @example
 * ```javascript
 * import { addressToHex } from './wasm-loader/loader.js';
 * const hex = addressToHex(brandedAddress);
 * ```
 */
export function addressToHex(address: Uint8Array): string {
	assertLength("Address", address, 20);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const addrPtr = malloc(20);
		const outPtr = malloc(42);

		writeBytes(address, addrPtr);
		const result = exports.primitives_address_to_hex(addrPtr, outPtr);
		checkResult(result);
		return readFixedString(outPtr, 42);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Convert address to checksummed hex (EIP-55).
 *
 * @see https://voltaire.tevm.sh/primitives/address for documentation
 * @since 0.0.0
 * @param address - 20-byte address (BrandedAddress guarantees correctness)
 * @returns Checksummed hex string
 * @example
 * ```javascript
 * import { addressToChecksumHex } from './wasm-loader/loader.js';
 * const checksummed = addressToChecksumHex(brandedAddress);
 * ```
 */
export function addressToChecksumHex(address: Uint8Array): string {
	assertLength("Address", address, 20);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const addrPtr = malloc(20);
		const outPtr = malloc(42);

		writeBytes(address, addrPtr);
		const result = exports.primitives_address_to_checksum_hex(addrPtr, outPtr);
		checkResult(result);
		return readFixedString(outPtr, 42);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Check if address is zero address.
 *
 * @see https://voltaire.tevm.sh/primitives/address for documentation
 * @since 0.0.0
 * @param address - 20-byte address
 * @returns True if zero address
 * @throws {Error} If address is invalid length
 * @example
 * ```javascript
 * import { addressIsZero } from './wasm-loader/loader.js';
 * const isZero = addressIsZero(address);
 * ```
 */
export function addressIsZero(address: Uint8Array): boolean {
	assertLength("Address", address, 20);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const addrPtr = malloc(20);
		writeBytes(address, addrPtr);
		return exports.primitives_address_is_zero(addrPtr) !== 0;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Compare two addresses for equality.
 *
 * @see https://voltaire.tevm.sh/primitives/address for documentation
 * @since 0.0.0
 * @param a - First address
 * @param b - Second address
 * @returns True if equal
 * @throws {Error} If addresses are invalid length
 * @example
 * ```javascript
 * import { addressEquals } from './wasm-loader/loader.js';
 * const equal = addressEquals(addr1, addr2);
 * ```
 */
export function addressEquals(a: Uint8Array, b: Uint8Array): boolean {
	assertLength("Address a", a, 20);
	assertLength("Address b", b, 20);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const aPtr = malloc(20);
		const bPtr = malloc(20);

		writeBytes(a, aPtr);
		writeBytes(b, bPtr);
		return exports.primitives_address_equals(aPtr, bPtr) !== 0;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Validate EIP-55 checksum.
 *
 * @see https://voltaire.tevm.sh/primitives/address for documentation
 * @since 0.0.0
 * @param hex - Hex string to validate
 * @returns True if checksum is valid
 * @throws {never} Never throws
 * @example
 * ```javascript
 * import { addressValidateChecksum } from './wasm-loader/loader.js';
 * const isValid = addressValidateChecksum('0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb');
 * ```
 */
export function addressValidateChecksum(hex: string): boolean {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hexPtr = writeString(hex);
		return exports.primitives_address_validate_checksum(hexPtr) !== 0;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Calculate CREATE contract address.
 *
 * @see https://voltaire.tevm.sh/primitives/address for documentation
 * @since 0.0.0
 * @param sender - Sender address (20 bytes)
 * @param nonce - Nonce
 * @returns Contract address (20 bytes)
 * @throws {Error} If calculation fails or inputs are invalid
 * @example
 * ```javascript
 * import { calculateCreateAddress } from './wasm-loader/loader.js';
 * const address = calculateCreateAddress(senderAddress, 5);
 * ```
 */
export function calculateCreateAddress(
	sender: Uint8Array,
	nonce: number | bigint,
): BrandedAddress {
	assertLength("Sender address", sender, 20);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const senderPtr = malloc(20);
		const outPtr = malloc(20);

		writeBytes(sender, senderPtr);
		const result = exports.primitives_calculate_create_address(
			senderPtr,
			BigInt(nonce),
			outPtr,
		);
		checkResult(result);
		return readBytes(outPtr, 20) as BrandedAddress;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Calculate CREATE2 contract address.
 *
 * @see https://voltaire.tevm.sh/primitives/address for documentation
 * @since 0.0.0
 * @param sender - Sender address (20 bytes)
 * @param salt - Salt (32 bytes)
 * @param initCode - Init code
 * @returns Contract address (20 bytes)
 * @throws {Error} If calculation fails or inputs are invalid
 * @example
 * ```javascript
 * import { calculateCreate2Address } from './wasm-loader/loader.js';
 * const address = calculateCreate2Address(sender, salt, initCode);
 * ```
 */
export function calculateCreate2Address(
	sender: Uint8Array,
	salt: Uint8Array,
	initCode: Uint8Array,
): BrandedAddress {
	assertLength("Sender address", sender, 20);
	assertLength("Salt", salt, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const senderPtr = malloc(20);
		const saltPtr = malloc(32);
		const codePtr = malloc(initCode.length);
		const outPtr = malloc(20);

		writeBytes(sender, senderPtr);
		writeBytes(salt, saltPtr);
		writeBytes(initCode, codePtr);
		const result = exports.primitives_calculate_create2_address(
			senderPtr,
			saltPtr,
			codePtr,
			initCode.length,
			outPtr,
		);
		checkResult(result);
		return readBytes(outPtr, 20) as BrandedAddress;
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// Keccak-256 API
// ============================================================================

/**
 * Compute Keccak-256 hash.
 *
 * @see https://voltaire.tevm.sh/primitives/hash for documentation
 * @since 0.0.0
 * @param data - Input data
 * @returns 32-byte hash
 * @throws {Error} If hashing fails
 * @example
 * ```javascript
 * import { keccak256 } from './wasm-loader/loader.js';
 * const hash = keccak256(new Uint8Array([1, 2, 3]));
 * ```
 */
export function keccak256(data: Uint8Array): HashType {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const dataPtr = malloc(data.length);
		const outPtr = malloc(32);

		writeBytes(data, dataPtr);
		const result = exports.primitives_keccak256(dataPtr, data.length, outPtr);
		checkResult(result);
		return readBytes(outPtr, 32) as HashType;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Convert hash to hex string
 * @param hash - 32-byte hash
 * @returns Hex string with 0x prefix
 */
export function hashToHex(hash: Uint8Array): string {
	assertLength("Hash", hash, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hashPtr = malloc(32);
		const outPtr = malloc(66);

		writeBytes(hash, hashPtr);
		const result = exports.primitives_hash_to_hex(hashPtr, outPtr);
		checkResult(result);
		return readFixedString(outPtr, 66);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Create hash from hex string
 * @param hex - Hex string (with or without 0x prefix)
 * @returns 32-byte hash
 */
export function hashFromHex(hex: string): HashType {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hexPtr = writeString(hex);
		const outPtr = malloc(32);

		const result = exports.primitives_hash_from_hex(hexPtr, outPtr);
		checkResult(result);
		return readBytes(outPtr, 32) as HashType;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Compare two hashes for equality (constant-time)
 * @param a - First hash
 * @param b - Second hash
 * @returns True if equal
 */
export function hashEquals(a: Uint8Array, b: Uint8Array): boolean {
	assertLength("Hash a", a, 32);
	assertLength("Hash b", b, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const aPtr = malloc(32);
		const bPtr = malloc(32);

		writeBytes(a, aPtr);
		writeBytes(b, bPtr);
		return exports.primitives_hash_equals(aPtr, bPtr) !== 0;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Hash message using EIP-191 format
 * @param message - Message to hash
 * @returns 32-byte hash
 */
export function eip191HashMessage(message: Uint8Array): HashType {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const msgPtr = malloc(message.length);
		const outPtr = malloc(32);

		writeBytes(message, msgPtr);
		const result = exports.primitives_eip191_hash_message(
			msgPtr,
			message.length,
			outPtr,
		);
		checkResult(result);
		return readBytes(outPtr, 32) as HashType;
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// Hash Algorithms API
// ============================================================================

/**
 * Compute SHA-256 hash.
 *
 * @see https://voltaire.tevm.sh/getting-started for documentation
 * @since 0.0.0
 * @param data - Input data
 * @returns 32-byte hash
 * @throws {Error} If hashing fails
 * @example
 * ```javascript
 * import { sha256 } from './wasm-loader/loader.js';
 * const hash = sha256(new Uint8Array([1, 2, 3]));
 * ```
 */
export function sha256(data: Uint8Array): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const dataPtr = malloc(data.length);
		const outPtr = malloc(32);

		writeBytes(data, dataPtr);
		const result = exports.primitives_sha256(dataPtr, data.length, outPtr);
		checkResult(result);
		return readBytes(outPtr, 32);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Compute RIPEMD-160 hash
 * @param data - Input data
 * @returns 20-byte hash
 */
export function ripemd160(data: Uint8Array): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const dataPtr = malloc(data.length);
		const outPtr = malloc(20);

		writeBytes(data, dataPtr);
		const result = exports.primitives_ripemd160(dataPtr, data.length, outPtr);
		checkResult(result);
		return readBytes(outPtr, 20);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Compute BLAKE2b hash
 * @param data - Input data
 * @returns 64-byte hash
 */
export function blake2b(data: Uint8Array): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const dataPtr = malloc(data.length);
		const outPtr = malloc(64);

		writeBytes(data, dataPtr);
		const result = exports.primitives_blake2b(dataPtr, data.length, outPtr, 64);
		checkResult(result);
		return readBytes(outPtr, 64);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Compute BLAKE2b hash with variable output length
 * @param data - Input data
 * @param outputLength - Output length in bytes (1-64)
 * @returns BLAKE2b hash of specified length
 */
export function blake2Hash(data: Uint8Array, outputLength: number): Uint8Array {
	if (
		!Number.isInteger(outputLength) ||
		outputLength < 1 ||
		outputLength > 64
	) {
		throw new Error(
			`BLAKE2b output length must be an integer in 1..64, got ${outputLength}`,
		);
	}
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		// BLAKE2b with digest length N is not a truncation of BLAKE2b-512, so
		// a module whose primitives_blake2b lacks the output length parameter
		// can only produce the 64-byte digest.
		if (
			!exports.blake2Hash &&
			exports.primitives_blake2b.length < 4 &&
			outputLength !== 64
		) {
			throw new Error(
				`Loaded WASM primitives_blake2b only supports 64-byte output, got ${outputLength}`,
			);
		}
		const dataPtr = malloc(data.length);
		// Always reserve 64 bytes so a module writing a full BLAKE2b-512
		// digest cannot overrun the buffer.
		const outPtr = malloc(64);

		writeBytes(data, dataPtr);

		const result = exports.blake2Hash
			? exports.blake2Hash(dataPtr, data.length, outPtr, outputLength)
			: exports.primitives_blake2b(dataPtr, data.length, outPtr, outputLength);

		checkResult(result);
		return readBytes(outPtr, outputLength);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Compute Solidity-style Keccak-256 hash of tightly packed data
 * @param packedData - Pre-packed data bytes
 * @returns 32-byte hash
 */
export function solidityKeccak256(packedData: Uint8Array): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const dataPtr = malloc(packedData.length);
		const outPtr = malloc(32);

		writeBytes(packedData, dataPtr);
		const result = exports.primitives_solidity_keccak256(
			dataPtr,
			packedData.length,
			outPtr,
		);
		checkResult(result);
		return readBytes(outPtr, 32);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Compute Solidity-style SHA-256 hash of tightly packed data
 * @param packedData - Pre-packed data bytes
 * @returns 32-byte hash
 */
export function soliditySha256(packedData: Uint8Array): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const dataPtr = malloc(packedData.length);
		const outPtr = malloc(32);

		writeBytes(packedData, dataPtr);
		const result = exports.primitives_solidity_sha256(
			dataPtr,
			packedData.length,
			outPtr,
		);
		checkResult(result);
		return readBytes(outPtr, 32);
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// RLP API
// ============================================================================

/**
 * Encode bytes as RLP
 * @param data - Data to encode
 * @returns RLP-encoded data
 */
export function rlpEncodeBytes(data: Uint8Array): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const dataPtr = malloc(data.length);
		const outPtr = malloc(data.length + 10); // RLP adds small overhead

		writeBytes(data, dataPtr);
		const resultLen = exports.primitives_rlp_encode_bytes(
			dataPtr,
			data.length,
			outPtr,
			data.length + 10,
		);
		if (resultLen < 0) {
			checkResult(resultLen);
		}
		return readBytes(outPtr, resultLen);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Encode unsigned integer as RLP
 * @param value - 32-byte big-endian u256
 * @returns RLP-encoded data
 */
export function rlpEncodeUint(value: Uint8Array): Uint8Array {
	assertLength("Uint256 value", value, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const valuePtr = malloc(32);
		const outPtr = malloc(40); // u256 RLP max size

		writeBytes(value, valuePtr);
		const resultLen = exports.primitives_rlp_encode_uint(valuePtr, outPtr, 40);
		if (resultLen < 0) {
			checkResult(resultLen);
		}
		return readBytes(outPtr, resultLen);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Convert RLP bytes to hex string
 * @param rlpData - RLP-encoded data
 * @returns Hex string with 0x prefix
 */
export function rlpToHex(rlpData: Uint8Array): string {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const dataPtr = malloc(rlpData.length);
		const outPtr = malloc(rlpData.length * 2 + 2);

		writeBytes(rlpData, dataPtr);
		const resultLen = exports.primitives_rlp_to_hex(
			dataPtr,
			rlpData.length,
			outPtr,
			rlpData.length * 2 + 2,
		);
		if (resultLen < 0) {
			checkResult(resultLen);
		}
		return readFixedString(outPtr, resultLen);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Convert hex string to RLP bytes
 * @param hex - Hex string (with or without 0x prefix)
 * @returns RLP bytes
 */
export function rlpFromHex(hex: string): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hexPtr = writeString(hex);
		const outPtr = malloc(hex.length); // Worst case: all hex chars

		const resultLen = exports.primitives_rlp_from_hex(
			hexPtr,
			outPtr,
			hex.length,
		);
		if (resultLen < 0) {
			checkResult(resultLen);
		}
		return readBytes(outPtr, resultLen);
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// Bytecode API
// ============================================================================

/**
 * Analyze bytecode to find JUMPDEST locations
 * @param code - EVM bytecode
 * @returns Array of JUMPDEST positions
 */
export function bytecodeAnalyzeJumpdests(code: Uint8Array): number[] {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const codePtr = malloc(code.length);
		const outPtr = malloc(code.length * 4); // u32 per potential JUMPDEST

		writeBytes(code, codePtr);
		const count = exports.primitives_bytecode_analyze_jumpdests(
			codePtr,
			code.length,
			outPtr,
			code.length,
		);
		if (count < 0) {
			checkResult(count);
		}

		// Read u32 array
		if (!wasmMemory) {
			throw new Error("WASM memory not initialized");
		}
		// CRITICAL: Get fresh buffer reference - wasmMemory.buffer may change after grow()
		const memory = new Uint32Array(wasmMemory.buffer);

		// Validate bounds
		if (outPtr < 0 || outPtr + count * 4 > wasmMemory.buffer.byteLength) {
			throw new Error(
				`Read u32 array out of bounds: outPtr=${outPtr}, count=${count}, memory.length=${wasmMemory.buffer.byteLength}`,
			);
		}

		const results: number[] = [];
		for (let i = 0; i < count; i++) {
			const value = memory[outPtr / 4 + i] ?? 0;
			results.push(value);
		}
		return results;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Check if position is at bytecode boundary
 * @param code - EVM bytecode
 * @param position - Position to check
 * @returns True if at boundary
 */
export function bytecodeIsBoundary(
	code: Uint8Array,
	position: number,
): boolean {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const codePtr = malloc(code.length);
		writeBytes(code, codePtr);
		return (
			exports.primitives_bytecode_is_boundary(
				codePtr,
				code.length,
				position,
			) !== 0
		);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Check if position is a valid JUMPDEST
 * @param code - EVM bytecode
 * @param position - Position to check
 * @returns True if valid JUMPDEST
 */
export function bytecodeIsValidJumpdest(
	code: Uint8Array,
	position: number,
): boolean {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const codePtr = malloc(code.length);
		writeBytes(code, codePtr);
		return (
			exports.primitives_bytecode_is_valid_jumpdest(
				codePtr,
				code.length,
				position,
			) !== 0
		);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Validate bytecode for basic correctness
 * @param code - EVM bytecode
 * @throws Error if bytecode is invalid
 */
export function bytecodeValidate(code: Uint8Array): void {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const codePtr = malloc(code.length);
		writeBytes(code, codePtr);
		const result = exports.primitives_bytecode_validate(codePtr, code.length);
		checkResult(result);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Get next program counter after current instruction
 * @param code - EVM bytecode
 * @param currentPc - Current program counter
 * @returns Next PC or undefined if at end of bytecode
 */
export function bytecodeGetNextPc(
	code: Uint8Array,
	currentPc: number,
): number | undefined {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const codePtr = malloc(code.length);
		writeBytes(code, codePtr);
		const nextPc = exports.primitives_bytecode_get_next_pc(
			codePtr,
			code.length,
			currentPc,
		);
		const nextPcBig = typeof nextPc === "bigint" ? nextPc : BigInt(nextPc);
		return nextPcBig < 0n ? undefined : Number(nextPcBig);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Instruction data structure (mirrors Zig packed struct)
 */
export interface Instruction {
	pc: number;
	opcode: number;
	pushSize: number;
}

/**
 * Scan bytecode and collect all instructions in range
 * @param code - EVM bytecode
 * @param startPc - Start program counter
 * @param endPc - End program counter (exclusive)
 * @returns Array of instructions
 */
export function bytecodeScan(
	code: Uint8Array,
	startPc: number,
	endPc: number,
): Instruction[] {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const codePtr = malloc(code.length);
		const outPtr = malloc(code.length * 8); // 8 bytes per instruction
		const outLenPtr = malloc(8);

		writeBytes(code, codePtr);

		if (!wasmMemory) {
			throw new Error("WASM memory not initialized");
		}

		// Write length to outLenPtr
		const lenView = new DataView(wasmMemory.buffer);
		lenView.setBigUint64(outLenPtr, BigInt(code.length * 8), true);

		const count = exports.primitives_bytecode_scan(
			codePtr,
			code.length,
			startPc,
			endPc,
			outPtr,
			outLenPtr,
		);

		if (count < 0) {
			checkResult(count);
		}

		// Read instructions from output buffer
		const instructions: Instruction[] = [];

		for (let i = 0; i < count; i++) {
			const offset = outPtr + i * 8;
			const view = new DataView(wasmMemory.buffer, offset, 8);

			instructions.push({
				pc: view.getUint32(0, true),
				opcode: view.getUint8(4),
				pushSize: view.getUint8(5),
			});
		}

		return instructions;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Fusion pattern data structure
 */
export interface FusionPattern {
	pc: number;
	patternType: number; // 1 = PUSH+OP, 2 = DUP+OP, etc.
	firstOpcode: number;
	secondOpcode: number;
}

/**
 * Detect instruction fusion patterns (optimizable sequences)
 * @param code - EVM bytecode
 * @returns Array of detected fusion patterns
 */
export function bytecodeDetectFusions(code: Uint8Array): FusionPattern[] {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const codePtr = malloc(code.length);
		const outPtr = malloc(code.length * 8); // 8 bytes per fusion
		const outLenPtr = malloc(8);

		writeBytes(code, codePtr);

		if (!wasmMemory) {
			throw new Error("WASM memory not initialized");
		}

		// Write length to outLenPtr
		const lenView = new DataView(wasmMemory.buffer);
		lenView.setBigUint64(outLenPtr, BigInt(code.length * 8), true);

		const count = exports.primitives_bytecode_detect_fusions(
			codePtr,
			code.length,
			outPtr,
			outLenPtr,
		);

		if (count < 0) {
			checkResult(count);
		}

		// Read fusions from output buffer
		const fusions: FusionPattern[] = [];

		for (let i = 0; i < count; i++) {
			const offset = outPtr + i * 8;
			const view = new DataView(wasmMemory.buffer, offset, 8);

			fusions.push({
				pc: view.getUint32(0, true),
				patternType: view.getUint8(4),
				firstOpcode: view.getUint8(5),
				secondOpcode: view.getUint8(6),
			});
		}

		return fusions;
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// U256 API
// ============================================================================

/**
 * Convert hex string to U256 (32-byte big-endian)
 * @param hex - Hex string (with or without 0x prefix)
 * @returns 32-byte U256 value
 */
export function u256FromHex(hex: string): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hexPtr = writeString(hex);
		const outPtr = malloc(32);

		const result = exports.primitives_u256_from_hex(hexPtr, outPtr);
		checkResult(result);
		return readBytes(outPtr, 32);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Convert U256 to hex string
 * @param value - 32-byte U256 value (big-endian)
 * @returns Hex string with 0x prefix (66 chars)
 */
export function u256ToHex(value: Uint8Array): string {
	assertLength("U256 value", value, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const valuePtr = malloc(32);
		const outPtr = malloc(66);

		writeBytes(value, valuePtr);
		const result = exports.primitives_u256_to_hex(valuePtr, outPtr, 66);
		checkResult(result);
		return readFixedString(outPtr, 66);
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// Hex API
// ============================================================================

/**
 * Convert hex string to bytes
 * @param hex - Hex string (with or without 0x prefix)
 * @returns Raw bytes
 */
export function hexToBytes(hex: string): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hexPtr = writeString(hex);
		const outPtr = malloc(hex.length); // Worst case: all hex chars become bytes

		const resultLen = exports.primitives_hex_to_bytes(
			hexPtr,
			outPtr,
			hex.length,
		);
		if (resultLen < 0) {
			checkResult(resultLen);
		}
		return readBytes(outPtr, resultLen);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Convert bytes to hex string
 * @param data - Raw bytes
 * @returns Hex string with 0x prefix
 */
export function bytesToHex(data: Uint8Array): string {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const dataPtr = malloc(data.length);
		const outPtr = malloc(data.length * 2 + 3); // "0x" + 2 chars per byte + null terminator

		writeBytes(data, dataPtr);
		const resultLen = exports.primitives_bytes_to_hex(
			dataPtr,
			data.length,
			outPtr,
			data.length * 2 + 3,
		);
		if (resultLen < 0) {
			checkResult(resultLen);
		}
		return readFixedString(outPtr, resultLen);
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// Transaction API
// ============================================================================

/**
 * Detect transaction type from serialized data
 * @param data - RLP-encoded transaction data
 * @returns Transaction type (0=Legacy, 1=EIP2930, 2=EIP1559, 3=EIP4844, 4=EIP7702)
 */
export function txDetectType(data: Uint8Array): number {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const dataPtr = malloc(data.length);
		writeBytes(data, dataPtr);
		const txType = exports.primitives_tx_detect_type(dataPtr, data.length);
		if (txType < 0) {
			checkResult(txType);
		}
		return txType;
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// Wallet API
// ============================================================================

/**
 * Generate a cryptographically secure random private key.
 *
 * @see https://voltaire.tevm.sh/getting-started for documentation
 * @since 0.0.0
 * @returns 32-byte private key
 * @throws {Error} If key generation fails
 * @example
 * ```javascript
 * import { generatePrivateKey } from './wasm-loader/loader.js';
 * const privateKey = generatePrivateKey();
 * ```
 */
export function generatePrivateKey(): PrivateKeyType {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const outPtr = malloc(32);
		const result = exports.primitives_generate_private_key(outPtr);
		checkResult(result);
		return readBytes(outPtr, 32) as PrivateKeyType;
	} finally {
		zeroScratch(savedOffset, memoryOffset);
		memoryOffset = savedOffset;
	}
}

/**
 * Compress uncompressed secp256k1 public key
 * @param uncompressed - 64-byte uncompressed public key (Secp256k1PublicKeyType guarantees correctness)
 * @returns 33-byte compressed public key (0x02/0x03 prefix + x coordinate)
 */
export function compressPublicKey(uncompressed: Uint8Array): Uint8Array {
	assertLength("Uncompressed public key", uncompressed, 64);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const uncompressedPtr = malloc(64);
		const outPtr = malloc(33);

		writeBytes(uncompressed, uncompressedPtr);
		const result = exports.primitives_compress_public_key(
			uncompressedPtr,
			outPtr,
		);
		checkResult(result);
		return readBytes(outPtr, 33);
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// Signature API (secp256k1)
// ============================================================================

/**
 * Sign message hash with private key using secp256k1.
 *
 * @see https://voltaire.tevm.sh/getting-started for documentation
 * @since 0.0.0
 * @param messageHash - 32-byte message hash
 * @param privateKey - 32-byte private key
 * @returns Object with r (32 bytes), s (32 bytes), and v (recovery ID 0-1)
 * @throws {Error} If signing fails
 * @example
 * ```javascript
 * import { secp256k1Sign } from './wasm-loader/loader.js';
 * const sig = secp256k1Sign(messageHash, privateKey);
 * ```
 */
export function secp256k1Sign(
	messageHash: Uint8Array,
	privateKey: Uint8Array,
): { r: Uint8Array; s: Uint8Array; v: number } {
	assertLength("Message hash", messageHash, 32);
	assertLength("Private key", privateKey, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hashPtr = malloc(32);
		const keyPtr = malloc(32);
		const sigPtr = malloc(64);
		const recidPtr = malloc(1);

		writeBytes(messageHash, hashPtr);
		writeBytes(privateKey, keyPtr);

		const result = exports.secp256k1Sign(hashPtr, keyPtr, sigPtr, recidPtr);
		if (result !== 0) {
			throw new Error("secp256k1 signing failed");
		}

		const sig = readBytes(sigPtr, 64);
		const recid = readBytes(recidPtr, 1);

		return {
			r: sig.slice(0, 32),
			s: sig.slice(32, 64),
			v: recid[0] ?? 0,
		};
	} finally {
		zeroScratch(savedOffset, memoryOffset);
		memoryOffset = savedOffset;
	}
}

/**
 * Verify ECDSA signature
 * @param messageHash - 32-byte message hash
 * @param r - R component (32 bytes)
 * @param s - S component (32 bytes)
 * @param publicKey - Uncompressed public key (64 bytes)
 * @returns True if signature is valid
 */
export function secp256k1Verify(
	messageHash: Uint8Array,
	r: Uint8Array,
	s: Uint8Array,
	publicKey: Uint8Array,
): boolean {
	assertLength("Message hash", messageHash, 32);
	assertLength("Signature r", r, 32);
	assertLength("Signature s", s, 32);
	assertLength("Public key", publicKey, 64);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hashPtr = malloc(32);
		const sigPtr = malloc(64);
		const pubKeyPtr = malloc(64);

		writeBytes(messageHash, hashPtr);
		const sig = new Uint8Array(64);
		sig.set(r, 0);
		sig.set(s, 32);
		writeBytes(sig, sigPtr);
		writeBytes(publicKey, pubKeyPtr);

		const result = exports.secp256k1Verify(hashPtr, sigPtr, pubKeyPtr);
		return result !== 0; // Returns 1 for valid, 0 for invalid
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Recover public key from ECDSA signature
 * @param messageHash - 32-byte message hash
 * @param r - R component (32 bytes)
 * @param s - S component (32 bytes)
 * @param v - Recovery parameter (0-3)
 * @returns Uncompressed public key (64 bytes)
 */
export function secp256k1RecoverPubkey(
	messageHash: Uint8Array,
	r: Uint8Array,
	s: Uint8Array,
	v: number,
): Secp256k1PublicKeyType {
	assertLength("Message hash", messageHash, 32);
	assertLength("Signature r", r, 32);
	assertLength("Signature s", s, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hashPtr = malloc(32);
		const rPtr = malloc(32);
		const sPtr = malloc(32);
		const outPtr = malloc(64);

		writeBytes(messageHash, hashPtr);
		writeBytes(r, rPtr);
		writeBytes(s, sPtr);

		const result = exports.primitives_secp256k1_recover_pubkey(
			hashPtr,
			rPtr,
			sPtr,
			v,
			outPtr,
		);
		checkResult(result);
		return readBytes(outPtr, 64) as Secp256k1PublicKeyType;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Recover Ethereum address from ECDSA signature
 * @param messageHash - 32-byte message hash
 * @param r - R component (32 bytes)
 * @param s - S component (32 bytes)
 * @param v - Recovery parameter (0-3)
 * @returns Ethereum address (20 bytes)
 */
export function secp256k1RecoverAddress(
	messageHash: Uint8Array,
	r: Uint8Array,
	s: Uint8Array,
	v: number,
): BrandedAddress {
	assertLength("Message hash", messageHash, 32);
	assertLength("Signature r", r, 32);
	assertLength("Signature s", s, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hashPtr = malloc(32);
		const rPtr = malloc(32);
		const sPtr = malloc(32);
		const outPtr = malloc(20);

		writeBytes(messageHash, hashPtr);
		writeBytes(r, rPtr);
		writeBytes(s, sPtr);

		const result = exports.primitives_secp256k1_recover_address(
			hashPtr,
			rPtr,
			sPtr,
			v,
			outPtr,
		);
		checkResult(result);
		return readBytes(outPtr, 20) as BrandedAddress;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Derive public key from private key
 * @param privateKey - 32-byte private key
 * @returns Uncompressed public key (64 bytes)
 */
export function secp256k1PubkeyFromPrivate(
	privateKey: Uint8Array,
): Secp256k1PublicKeyType {
	assertLength("Private key", privateKey, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const keyPtr = malloc(32);
		const outPtr = malloc(64);

		writeBytes(privateKey, keyPtr);

		const result = exports.primitives_secp256k1_pubkey_from_private(
			keyPtr,
			outPtr,
		);
		checkResult(result);
		return readBytes(outPtr, 64) as Secp256k1PublicKeyType;
	} finally {
		zeroScratch(savedOffset, memoryOffset);
		memoryOffset = savedOffset;
	}
}

/**
 * Validate ECDSA signature components
 * @param r - R component (32 bytes)
 * @param s - S component (32 bytes)
 * @returns True if signature is valid
 */
export function secp256k1ValidateSignature(
	r: Uint8Array,
	s: Uint8Array,
): boolean {
	assertLength("Signature r", r, 32);
	assertLength("Signature s", s, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const rPtr = malloc(32);
		const sPtr = malloc(32);

		writeBytes(r, rPtr);
		writeBytes(s, sPtr);

		return exports.primitives_secp256k1_validate_signature(rPtr, sPtr) !== 0;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Normalize signature to canonical form (low-s)
 * @param r - R component (32 bytes)
 * @param s - S component (32 bytes)
 * @returns Normalized [r, s] components
 */
export function signatureNormalize(
	r: Uint8Array,
	s: Uint8Array,
): [Uint8Array, Uint8Array] {
	assertLength("Signature r", r, 32);
	assertLength("Signature s", s, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const rPtr = malloc(32);
		const sPtr = malloc(32);

		writeBytes(r, rPtr);
		writeBytes(s, sPtr);

		// This modifies s in-place if needed
		exports.primitives_signature_normalize(rPtr, sPtr);

		// Read back the (potentially modified) values
		const normalizedR = readBytes(rPtr, 32);
		const normalizedS = readBytes(sPtr, 32);
		return [normalizedR, normalizedS];
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Check if signature is in canonical form
 * @param r - R component (32 bytes)
 * @param s - S component (32 bytes)
 * @returns True if signature is canonical
 */
export function signatureIsCanonical(r: Uint8Array, s: Uint8Array): boolean {
	assertLength("Signature r", r, 32);
	assertLength("Signature s", s, 32);
	// Avoid WASM differences by performing canonicality check in JS:
	// 1 <= r < n and 1 <= s <= n/2 where n is secp256k1 curve order
	const SECP256K1_N =
		0xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141n;
	const HALF_N = SECP256K1_N >> 1n;

	const toBigInt = (bytes: Uint8Array): bigint => {
		let v = 0n;
		for (let i = 0; i < 32; i++) v = (v << 8n) | BigInt(bytes[i] ?? 0);
		return v;
	};

	const rBig = toBigInt(r);
	const sBig = toBigInt(s);

	if (rBig === 0n || rBig >= SECP256K1_N) return false;
	if (sBig === 0n || sBig > HALF_N) return false;
	return true;
}

/**
 * Parse signature from compact format
 * @param sigData - Signature bytes (64 or 65 bytes)
 * @returns [r, s, v] components
 */
export function signatureParse(
	sigData: Uint8Array,
): [Uint8Array, Uint8Array, Uint8Array] {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const sigPtr = malloc(sigData.length);
		const rPtr = malloc(32);
		const sPtr = malloc(32);
		const vPtr = malloc(1);

		writeBytes(sigData, sigPtr);

		const result = exports.primitives_signature_parse(
			sigPtr,
			sigData.length,
			rPtr,
			sPtr,
			vPtr,
		);
		checkResult(result);

		const r = readBytes(rPtr, 32);
		const s = readBytes(sPtr, 32);
		const v = readBytes(vPtr, 1);
		return [r, s, v];
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Serialize signature to compact format
 * @param r - R component (32 bytes)
 * @param s - S component (32 bytes)
 * @param v - Recovery parameter
 * @param includeV - Whether to include v byte
 * @returns Serialized signature
 */
export function signatureSerialize(
	r: Uint8Array,
	s: Uint8Array,
	v: number,
	includeV: boolean,
): Uint8Array {
	assertLength("Signature r", r, 32);
	assertLength("Signature s", s, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const rPtr = malloc(32);
		const sPtr = malloc(32);
		const outPtr = malloc(65);

		writeBytes(r, rPtr);
		writeBytes(s, sPtr);

		const resultLen = exports.primitives_signature_serialize(
			rPtr,
			sPtr,
			v,
			includeV ? 1 : 0,
			outPtr,
		);
		if (resultLen < 0) {
			checkResult(resultLen);
		}

		return readBytes(outPtr, resultLen);
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// ABI API
// ============================================================================

/**
 * Compute function selector from signature.
 *
 * @see https://voltaire.tevm.sh/primitives/abi for documentation
 * @since 0.0.0
 * @param signature - Function signature string (e.g., "transfer(address,uint256)")
 * @returns 4-byte selector
 * @throws {Error} If signature is invalid
 * @example
 * ```javascript
 * import { abiComputeSelector } from './wasm-loader/loader.js';
 * const selector = abiComputeSelector('transfer(address,uint256)');
 * ```
 */
export function abiComputeSelector(signature: string): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const sigPtr = writeString(signature);
		const outPtr = malloc(4);

		const result = exports.primitives_abi_compute_selector(sigPtr, outPtr);
		checkResult(result);
		return readBytes(outPtr, 4);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Encode ABI parameters
 * @param types - Array of type strings (e.g., ["address", "uint256", "bool"])
 * @param values - Array of value strings (e.g., ["0x...", "42", "true"])
 * @returns Encoded ABI data
 */
export function abiEncodeParameters(
	types: string[],
	values: string[],
): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();

		// Convert arrays to JSON strings
		const typesJson = JSON.stringify(types);
		const valuesJson = JSON.stringify(values);

		const typesPtr = writeString(typesJson);
		const valuesPtr = writeString(valuesJson);

		// Allocate output buffer (estimate: 32 bytes per parameter + overhead)
		const estimatedSize = types.length * 64 + 1024;
		const outPtr = malloc(estimatedSize);

		const resultLen = exports.primitives_abi_encode_parameters(
			typesPtr,
			valuesPtr,
			outPtr,
			estimatedSize,
		);

		if (resultLen < 0) {
			checkResult(resultLen);
		}

		return readBytes(outPtr, resultLen);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Decode ABI parameters
 * @param data - Encoded ABI data
 * @param types - Array of type strings (e.g., ["address", "uint256", "bool"])
 * @returns Array of decoded value strings
 */
export function abiDecodeParameters(
	data: Uint8Array,
	types: string[],
): string[] {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();

		// Convert types array to JSON string
		const typesJson = JSON.stringify(types);

		const dataPtr = malloc(data.length);
		writeBytes(data, dataPtr);

		const typesPtr = writeString(typesJson);

		// Allocate output buffer for JSON result (estimate: 66 bytes per value + overhead)
		const estimatedSize = types.length * 128 + 1024;
		const outPtr = malloc(estimatedSize);

		const resultLen = exports.primitives_abi_decode_parameters(
			dataPtr,
			data.length,
			typesPtr,
			outPtr,
			estimatedSize,
		);

		if (resultLen < 0) {
			checkResult(resultLen);
		}

		// Read JSON string result
		const jsonStr = readFixedString(outPtr, resultLen);

		// Parse JSON array
		return JSON.parse(jsonStr) as string[];
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Encode function data (selector + parameters)
 * @param signature - Function signature string (e.g., "transfer(address,uint256)")
 * @param types - Array of parameter type strings
 * @param values - Array of parameter value strings
 * @returns Encoded function data with selector prefix
 */
export function abiEncodeFunctionData(
	signature: string,
	types: string[],
	values: string[],
): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();

		const sigPtr = writeString(signature);
		const typesJson = JSON.stringify(types);
		const valuesJson = JSON.stringify(values);
		const typesPtr = writeString(typesJson);
		const valuesPtr = writeString(valuesJson);

		const estimatedSize = 4 + types.length * 64 + 1024;
		const outPtr = malloc(estimatedSize);

		const resultLen = exports.primitives_abi_encode_function_data(
			sigPtr,
			typesPtr,
			valuesPtr,
			outPtr,
			estimatedSize,
		);

		if (resultLen < 0) {
			checkResult(resultLen);
		}

		return readBytes(outPtr, resultLen);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Decode function data (extract selector and decode parameters)
 * @param data - Encoded function data
 * @param types - Array of expected parameter types
 * @returns Object with selector and decoded parameters
 */
export function abiDecodeFunctionData(
	data: Uint8Array,
	types: string[],
): { selector: Uint8Array; parameters: string[] } {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();

		const dataPtr = malloc(data.length);
		writeBytes(data, dataPtr);

		const typesJson = JSON.stringify(types);
		const typesPtr = writeString(typesJson);

		const selectorPtr = malloc(4);
		const estimatedSize = types.length * 128 + 1024;
		const outPtr = malloc(estimatedSize);

		const resultLen = exports.primitives_abi_decode_function_data(
			dataPtr,
			data.length,
			typesPtr,
			selectorPtr,
			outPtr,
			estimatedSize,
		);

		if (resultLen < 0) {
			checkResult(resultLen);
		}

		const selector = readBytes(selectorPtr, 4);
		const jsonStr = readFixedString(outPtr, resultLen);
		const parameters = JSON.parse(jsonStr) as string[];

		return { selector, parameters };
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Encode packed (non-standard compact encoding)
 * @param types - Array of type strings
 * @param values - Array of value strings
 * @returns Packed encoding (no padding)
 */
export function abiEncodePacked(types: string[], values: string[]): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();

		const typesJson = JSON.stringify(types);
		const valuesJson = JSON.stringify(values);
		const typesPtr = writeString(typesJson);
		const valuesPtr = writeString(valuesJson);

		const estimatedSize = types.length * 32 + 1024;
		const outPtr = malloc(estimatedSize);

		const resultLen = exports.primitives_abi_encode_packed(
			typesPtr,
			valuesPtr,
			outPtr,
			estimatedSize,
		);

		if (resultLen < 0) {
			checkResult(resultLen);
		}

		return readBytes(outPtr, resultLen);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Estimate gas cost for calldata
 * @param data - Calldata bytes
 * @returns Estimated gas cost
 */
export function abiEstimateGas(data: Uint8Array): bigint {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();

		const dataPtr = malloc(data.length);
		writeBytes(data, dataPtr);

		const gas = exports.primitives_abi_estimate_gas(dataPtr, data.length);

		if (gas < 0) {
			checkResult(Number(gas));
		}

		return BigInt(gas);
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// Access List API (EIP-2930)
// ============================================================================

const ACCESS_LIST_ENTRY_SIZE = 28; // wasm32 extern struct: [20]u8 + u32 ptr + u32 len
const ACCESS_LIST_ADDRESS_SAVINGS = 200n; // 2600 cold account - 2400 access list
const ACCESS_LIST_STORAGE_KEY_SAVINGS = 200n; // 2100 cold storage - 1900 access list

/**
 * Calculate gas cost for access list
 * @param accessList - Access list items
 * @returns Gas cost
 */
function writeAccessListKeys(
	storageKeys: Uint8Array[],
	entryIdx: number,
): number {
	if (storageKeys.length === 0) return 0;
	const keysPtr = malloc(storageKeys.length * 32);
	for (let j = 0; j < storageKeys.length; j++) {
		const key = storageKeys[j];
		if (!key)
			throw new Error(`Storage key at [${entryIdx}][${j}] is undefined`);
		assertLength("Storage key", key, 32);
		writeBytes(key, keysPtr + j * 32);
	}
	return keysPtr;
}

function writeAccessListEntries(
	accessList: Array<{ address: Uint8Array; storageKeys: Uint8Array[] }>,
): number {
	const keyPtrs = accessList.map((item, i) => {
		if (!item) throw new Error(`Access list item at index ${i} is undefined`);
		assertLength("Access list address", item.address, 20);
		return writeAccessListKeys(item.storageKeys, i);
	});
	const entriesPtr = malloc(accessList.length * ACCESS_LIST_ENTRY_SIZE);
	if (!wasmMemory) throw new Error("WASM memory not initialized");
	const view = new DataView(wasmMemory.buffer);
	const memory = new Uint8Array(wasmMemory.buffer);
	for (let i = 0; i < accessList.length; i++) {
		const item = accessList[i];
		if (!item) continue;
		const base = entriesPtr + i * ACCESS_LIST_ENTRY_SIZE;
		memory.set(item.address, base);
		view.setUint32(base + 20, keyPtrs[i] ?? 0, true);
		view.setUint32(base + 24, item.storageKeys.length, true);
	}
	return entriesPtr;
}

export function accessListGasCost(
	accessList: Array<{ address: Uint8Array; storageKeys: Uint8Array[] }>,
): bigint {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const outPtr = malloc(8);
		const entriesPtr =
			accessList.length === 0 ? 0 : writeAccessListEntries(accessList);
		const result = exports.primitives_access_list_gas_cost(
			entriesPtr,
			accessList.length,
			outPtr,
		);
		checkResult(result);
		if (!wasmMemory) throw new Error("WASM memory not initialized");
		return new DataView(wasmMemory.buffer).getBigUint64(outPtr, true);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Calculate gas savings from using access list
 * @param accessList - Access list items
 * @returns Gas savings
 */
export function accessListGasSavings(
	accessList: Array<{ address: Uint8Array; storageKeys: Uint8Array[] }>,
): bigint {
	getExports();
	let savings = 0n;
	for (const item of accessList) {
		assertLength("Access list address", item.address, 20);
		savings += ACCESS_LIST_ADDRESS_SAVINGS;
		for (const key of item.storageKeys) {
			assertLength("Storage key", key, 32);
		}
		savings +=
			BigInt(item.storageKeys.length) * ACCESS_LIST_STORAGE_KEY_SAVINGS;
	}
	return savings;
}

/**
 * Check if address is in access list
 * @param accessList - Access list items
 * @param address - Address to check
 * @returns True if address is in list
 */
export function accessListIncludesAddress(
	accessList: Array<{ address: Uint8Array; storageKeys: Uint8Array[] }>,
	address: Uint8Array,
): boolean {
	assertLength("Address", address, 20);
	getExports();
	for (const item of accessList) {
		assertLength("Access list address", item.address, 20);
		if (addressEquals(item.address, address)) {
			return true;
		}
	}
	return false;
}

/**
 * Check if storage key is in access list for address
 * @param accessList - Access list items
 * @param address - Address to check
 * @param storageKey - Storage key to check
 * @returns True if storage key is in list
 */
export function accessListIncludesStorageKey(
	accessList: Array<{ address: Uint8Array; storageKeys: Uint8Array[] }>,
	address: Uint8Array,
	storageKey: Uint8Array,
): boolean {
	assertLength("Address", address, 20);
	assertLength("Storage key", storageKey, 32);
	getExports();
	for (const item of accessList) {
		assertLength("Access list address", item.address, 20);
		if (!addressEquals(item.address, address)) continue;
		for (const key of item.storageKeys) {
			assertLength("Storage key", key, 32);
			if (hashEquals(key, storageKey)) {
				return true;
			}
		}
	}
	return false;
}

// ============================================================================
// Authorization API (EIP-7702)
// ============================================================================

/**
 * Validate authorization structure
 * @param auth - Authorization to validate
 * @throws Error if invalid
 */
export function authorizationValidate(auth: {
	chainId: bigint;
	address: Uint8Array;
	nonce: bigint;
	yParity: number;
	r: bigint;
	s: bigint;
}): void {
	assertLength("Authorization address", auth.address, 20);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		// PrimitivesAuthorization extern struct (112 bytes, 8-byte aligned):
		// 0: chain_id (u64), 8: address ([20]u8), 28..32: pad, 32: nonce (u64),
		// 40: v (u64), 48: r ([32]u8), 80: s ([32]u8)
		const authPtr = malloc(112);

		if (!wasmMemory) {
			throw new Error("WASM memory not initialized");
		}

		// Write authorization structure
		const view = new DataView(wasmMemory.buffer);
		const memory = new Uint8Array(wasmMemory.buffer);

		memory.fill(0, authPtr, authPtr + 112);
		view.setBigUint64(authPtr, auth.chainId, true);
		memory.set(auth.address, authPtr + 8);
		view.setBigUint64(authPtr + 32, auth.nonce, true);
		view.setBigUint64(authPtr + 40, BigInt(auth.yParity), true);

		// Write r and s as big-endian
		const rBytes = new Uint8Array(32);
		const sBytes = new Uint8Array(32);
		const rView = new DataView(rBytes.buffer);
		const sView = new DataView(sBytes.buffer);
		rView.setBigUint64(0, auth.r >> 192n, false);
		rView.setBigUint64(8, (auth.r >> 128n) & 0xffffffffffffffffn, false);
		rView.setBigUint64(16, (auth.r >> 64n) & 0xffffffffffffffffn, false);
		rView.setBigUint64(24, auth.r & 0xffffffffffffffffn, false);
		sView.setBigUint64(0, auth.s >> 192n, false);
		sView.setBigUint64(8, (auth.s >> 128n) & 0xffffffffffffffffn, false);
		sView.setBigUint64(16, (auth.s >> 64n) & 0xffffffffffffffffn, false);
		sView.setBigUint64(24, auth.s & 0xffffffffffffffffn, false);

		memory.set(rBytes, authPtr + 48);
		memory.set(sBytes, authPtr + 80);

		const result = exports.primitives_authorization_validate(authPtr);
		checkResult(result);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Calculate signing hash for authorization
 * @param chainId - Chain ID
 * @param address - Target address
 * @param nonce - Nonce
 * @returns Signing hash
 */
export function authorizationSigningHash(
	chainId: bigint,
	address: Uint8Array,
	nonce: bigint,
): Uint8Array {
	assertLength("Authorization address", address, 20);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const addrPtr = malloc(20);
		const outPtr = malloc(32);

		writeBytes(address, addrPtr);

		const result = exports.primitives_authorization_signing_hash(
			chainId,
			addrPtr,
			nonce,
			outPtr,
		);
		checkResult(result);

		return readBytes(outPtr, 32);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Recover authority (signer) from authorization
 * @param auth - Authorization to recover from
 * @returns Recovered authority address
 */
export function authorizationAuthority(auth: {
	chainId: bigint;
	address: Uint8Array;
	nonce: bigint;
	yParity: number;
	r: bigint;
	s: bigint;
}): Uint8Array {
	assertLength("Authorization address", auth.address, 20);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		// PrimitivesAuthorization extern struct (112 bytes, 8-byte aligned)
		const authPtr = malloc(112);
		const outPtr = malloc(20);

		if (!wasmMemory) {
			throw new Error("WASM memory not initialized");
		}

		// Write authorization structure (same as validate)
		const view = new DataView(wasmMemory.buffer);
		const memory = new Uint8Array(wasmMemory.buffer);

		memory.fill(0, authPtr, authPtr + 112);
		view.setBigUint64(authPtr, auth.chainId, true);
		memory.set(auth.address, authPtr + 8);
		view.setBigUint64(authPtr + 32, auth.nonce, true);
		view.setBigUint64(authPtr + 40, BigInt(auth.yParity), true);

		const rBytes = new Uint8Array(32);
		const sBytes = new Uint8Array(32);
		const rView = new DataView(rBytes.buffer);
		const sView = new DataView(sBytes.buffer);
		rView.setBigUint64(0, auth.r >> 192n, false);
		rView.setBigUint64(8, (auth.r >> 128n) & 0xffffffffffffffffn, false);
		rView.setBigUint64(16, (auth.r >> 64n) & 0xffffffffffffffffn, false);
		rView.setBigUint64(24, auth.r & 0xffffffffffffffffn, false);
		sView.setBigUint64(0, auth.s >> 192n, false);
		sView.setBigUint64(8, (auth.s >> 128n) & 0xffffffffffffffffn, false);
		sView.setBigUint64(16, (auth.s >> 64n) & 0xffffffffffffffffn, false);
		sView.setBigUint64(24, auth.s & 0xffffffffffffffffn, false);

		memory.set(rBytes, authPtr + 48);
		memory.set(sBytes, authPtr + 80);

		const result = exports.primitives_authorization_authority(authPtr, outPtr);
		checkResult(result);

		return readBytes(outPtr, 20);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Calculate gas cost for authorization list
 * @param authCount - Number of authorizations
 * @param emptyAccounts - Number of empty accounts
 * @returns Gas cost
 */
export function authorizationGasCost(
	authCount: number,
	emptyAccounts: number,
): bigint {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		return exports.primitives_authorization_gas_cost(authCount, emptyAccounts);
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// Blob API (EIP-4844)
// ============================================================================

/**
 * Blob size constant (131072 bytes = 128 KB).
 *
 * @see https://voltaire.tevm.sh/primitives/blob for documentation
 * @since 0.0.0
 * @example
 * ```javascript
 * import { BLOB_SIZE } from './wasm-loader/loader.js';
 * console.log(`Blob size: ${BLOB_SIZE} bytes`);
 * ```
 */
export const BLOB_SIZE = 131072;

/**
 * Encode data as blob (with length prefix)
 * @param data - Data to encode
 * @returns Blob (131072 bytes)
 */
export function blobFromData(data: Uint8Array): Uint8Array {
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const dataPtr = malloc(data.length);
		const blobPtr = malloc(BLOB_SIZE);

		writeBytes(data, dataPtr);
		const result = exports.primitives_blob_from_data(
			dataPtr,
			data.length,
			blobPtr,
		);
		checkResult(result);
		return readBytes(blobPtr, BLOB_SIZE);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Decode blob to extract original data
 * @param blob - Blob data (131072 bytes)
 * @returns Original data
 */
export function blobToData(blob: Uint8Array): Uint8Array {
	assertLength("Blob", blob, BLOB_SIZE);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const blobPtr = malloc(BLOB_SIZE);
		const outPtr = malloc(BLOB_SIZE); // Max size
		const outLenPtr = malloc(4); // wasm32 usize pointer (4 bytes)

		writeBytes(blob, blobPtr);
		const result = exports.primitives_blob_to_data(blobPtr, outPtr, outLenPtr);
		checkResult(result);

		// Read length (wasm32 usize = 32-bit little-endian unsigned int)
		if (!wasmMemory) {
			throw new Error("WASM memory not initialized");
		}
		const memory = new DataView(wasmMemory.buffer);
		const dataLen = memory.getUint32(outLenPtr, true);

		return readBytes(outPtr, dataLen);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Validate blob size
 * @param blobLen - Length to validate
 * @returns true if valid blob size
 */
export function blobIsValid(blobLen: number): boolean {
	const exports = getExports();
	return exports.primitives_blob_is_valid(blobLen) !== 0;
}

/**
 * Calculate total blob gas for number of blobs
 * @param blobCount - Number of blobs
 * @returns Total blob gas
 */
export function blobCalculateGas(blobCount: number): bigint {
	const exports = getExports();
	return exports.primitives_blob_calculate_gas(blobCount);
}

/**
 * Estimate number of blobs needed for data size
 * @param dataSize - Size of data in bytes
 * @returns Number of blobs required
 */
export function blobEstimateCount(dataSize: number): number {
	const exports = getExports();
	return exports.primitives_blob_estimate_count(dataSize);
}

/**
 * Calculate blob gas price from excess blob gas
 * @param excessBlobGas - Excess blob gas
 * @returns Blob gas price
 */
export function blobCalculateGasPrice(excessBlobGas: bigint): bigint {
	const exports = getExports();
	return exports.primitives_blob_calculate_gas_price(excessBlobGas);
}

/**
 * Calculate excess blob gas for next block
 * @param parentExcess - Parent block excess blob gas
 * @param parentUsed - Parent block blob gas used
 * @returns Excess blob gas for next block
 */
export function blobCalculateExcessGas(
	parentExcess: bigint,
	parentUsed: bigint,
): bigint {
	const exports = getExports();
	return exports.primitives_blob_calculate_excess_gas(parentExcess, parentUsed);
}

// ============================================================================
// Event Log API
// ============================================================================

/**
 * Check if event log matches address filter
 * @param logAddress - Log address (20 bytes)
 * @param filterAddresses - Array of filter addresses
 * @returns true if matches
 */
export function eventLogMatchesAddress(
	logAddress: Uint8Array,
	filterAddresses: Uint8Array[],
): boolean {
	assertLength("Log address", logAddress, 20);
	for (let i = 0; i < filterAddresses.length; i++) {
		const addr = filterAddresses[i];
		if (!addr) {
			throw new Error(`Filter address at index ${i} is undefined`);
		}
		assertLength(`Filter address[${i}]`, addr, 20);
	}
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();

		// Write log address
		const logAddrPtr = malloc(20);
		writeBytes(logAddress, logAddrPtr);

		// Write filter addresses as contiguous array
		const filterPtr = malloc(filterAddresses.length * 20);
		for (let i = 0; i < filterAddresses.length; i++) {
			const addr = filterAddresses[i];
			if (!addr) {
				throw new Error(`Filter address at index ${i} is undefined`);
			}
			writeBytes(addr, filterPtr + i * 20);
		}

		const result = exports.primitives_eventlog_matches_address(
			logAddrPtr,
			filterPtr,
			filterAddresses.length,
		);

		return result !== 0;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Check if event log matches single topic filter
 * @param logTopic - Log topic (32 bytes)
 * @param filterTopic - Filter topic (32 bytes) or null
 * @returns true if matches
 */
export function eventLogMatchesTopic(
	logTopic: Uint8Array,
	filterTopic: Uint8Array | null,
): boolean {
	assertLength("Log topic", logTopic, 32);
	if (filterTopic !== null) {
		assertLength("Filter topic", filterTopic, 32);
	}
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();

		const logTopicPtr = malloc(32);
		writeBytes(logTopic, logTopicPtr);

		const filterTopicPtr = malloc(32);
		const nullTopic = filterTopic === null ? 1 : 0;

		if (filterTopic !== null) {
			writeBytes(filterTopic, filterTopicPtr);
		}

		const result = exports.primitives_eventlog_matches_topic(
			logTopicPtr,
			filterTopicPtr,
			nullTopic,
		);

		return result !== 0;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Check if event log matches topic array filter
 * @param logTopics - Array of log topics
 * @param filterTopics - Array of filter topics (null entries match any)
 * @returns true if matches
 */
function writeValidatedLogTopics(logTopics: Uint8Array[]): number {
	const logTopicsPtr = malloc(logTopics.length * 32);
	for (let i = 0; i < logTopics.length; i++) {
		const topic = logTopics[i];
		if (!topic) throw new Error(`Log topic at index ${i} is undefined`);
		writeBytes(topic, logTopicsPtr + i * 32);
	}
	return logTopicsPtr;
}

function writeFilterTopics(filterTopics: (Uint8Array | null)[]): {
	filterTopicsPtr: number;
	filterNullsPtr: number;
} {
	const filterTopicsPtr = malloc(filterTopics.length * 32);
	const filterNullsPtr = malloc(filterTopics.length * 4);
	if (!wasmMemory) throw new Error("WASM memory not initialized");
	const memory = new Int32Array(wasmMemory.buffer);
	for (let i = 0; i < filterTopics.length; i++) {
		const filterTopic = filterTopics[i];
		const idx = filterNullsPtr / 4 + i;
		if (filterTopic === null || filterTopic === undefined) {
			memory[idx] = 1;
		} else {
			memory[idx] = 0;
			writeBytes(filterTopic, filterTopicsPtr + i * 32);
		}
	}
	return { filterTopicsPtr, filterNullsPtr };
}

export function eventLogMatchesTopics(
	logTopics: Uint8Array[],
	filterTopics: (Uint8Array | null)[],
): boolean {
	for (let i = 0; i < logTopics.length; i++) {
		const topic = logTopics[i];
		if (!topic) throw new Error(`Log topic at index ${i} is undefined`);
		assertLength(`Log topic[${i}]`, topic, 32);
	}
	for (let i = 0; i < filterTopics.length; i++) {
		const filterTopic = filterTopics[i];
		if (filterTopic !== null && filterTopic !== undefined) {
			assertLength(`Filter topic[${i}]`, filterTopic, 32);
		}
	}
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const logTopicsPtr = writeValidatedLogTopics(logTopics);
		const { filterTopicsPtr, filterNullsPtr } = writeFilterTopics(filterTopics);

		const result = exports.primitives_eventlog_matches_topics(
			logTopicsPtr,
			logTopics.length,
			filterTopicsPtr,
			filterNullsPtr,
			filterTopics.length,
		);

		return result !== 0;
	} finally {
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// X25519 Operations
// ============================================================================

/**
 * Derive X25519 public key from secret key
 * @param secretKey - 32-byte secret key
 * @returns 32-byte public key
 */
export function x25519DerivePublicKey(secretKey: Uint8Array): Uint8Array {
	assertLength("X25519 secret key", secretKey, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const secretPtr = malloc(32);
		const pubKeyPtr = malloc(32);

		writeBytes(secretKey, secretPtr);

		const result = exports.x25519DerivePublicKey(secretPtr, pubKeyPtr);
		if (result !== 0) {
			throw new Error("X25519 public key derivation failed");
		}

		return readBytes(pubKeyPtr, 32);
	} finally {
		zeroScratch(savedOffset, memoryOffset);
		memoryOffset = savedOffset;
	}
}

/**
 * Perform X25519 scalar multiplication (ECDH)
 * @param secretKey - Your 32-byte secret key
 * @param publicKey - Their 32-byte public key
 * @returns 32-byte shared secret
 */
export function x25519Scalarmult(
	secretKey: Uint8Array,
	publicKey: Uint8Array,
): Uint8Array {
	assertLength("X25519 secret key", secretKey, 32);
	assertLength("X25519 public key", publicKey, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const secretPtr = malloc(32);
		const pubKeyPtr = malloc(32);
		const sharedPtr = malloc(32);

		writeBytes(secretKey, secretPtr);
		writeBytes(publicKey, pubKeyPtr);

		const result = exports.x25519Scalarmult(secretPtr, pubKeyPtr, sharedPtr);
		if (result !== 0) {
			throw new Error("X25519 scalar multiplication failed");
		}

		return readBytes(sharedPtr, 32);
	} finally {
		zeroScratch(savedOffset, memoryOffset);
		memoryOffset = savedOffset;
	}
}

/**
 * Generate X25519 keypair from seed
 * @param seed - 32-byte seed
 * @returns Object with secretKey (32 bytes) and publicKey (32 bytes)
 */
export function x25519KeypairFromSeed(seed: Uint8Array): {
	secretKey: Uint8Array;
	publicKey: Uint8Array;
} {
	assertLength("X25519 seed", seed, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const seedPtr = malloc(32);
		const secretPtr = malloc(32);
		const pubKeyPtr = malloc(32);

		writeBytes(seed, seedPtr);

		const result = exports.x25519KeypairFromSeed(seedPtr, secretPtr, pubKeyPtr);
		if (result !== 0) {
			throw new Error("X25519 keypair generation failed");
		}

		return {
			secretKey: readBytes(secretPtr, 32),
			publicKey: readBytes(pubKeyPtr, 32),
		};
	} finally {
		zeroScratch(savedOffset, memoryOffset);
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// Ed25519 Operations
// ============================================================================

/**
 * Sign message with Ed25519 secret key
 * @param message - Message to sign (any length)
 * @param secretKey - 64-byte secret key
 * @returns 64-byte signature
 */
export function ed25519Sign(
	message: Uint8Array,
	secretKey: Uint8Array,
): Uint8Array {
	assertLength("Ed25519 secret key", secretKey, 64);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const msgPtr = malloc(message.length);
		const secretPtr = malloc(64);
		const sigPtr = malloc(64);

		writeBytes(message, msgPtr);
		writeBytes(secretKey, secretPtr);

		const result = exports.ed25519Sign(
			msgPtr,
			message.length,
			secretPtr,
			sigPtr,
		);
		if (result !== 0) {
			throw new Error("Ed25519 signing failed");
		}

		return readBytes(sigPtr, 64);
	} finally {
		zeroScratch(savedOffset, memoryOffset);
		memoryOffset = savedOffset;
	}
}

/**
 * Verify Ed25519 signature
 * @param message - Message that was signed
 * @param signature - 64-byte signature
 * @param publicKey - 32-byte public key
 * @returns True if signature is valid
 */
export function ed25519Verify(
	message: Uint8Array,
	signature: Uint8Array,
	publicKey: Uint8Array,
): boolean {
	assertLength("Ed25519 signature", signature, 64);
	assertLength("Ed25519 public key", publicKey, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const msgPtr = malloc(message.length);
		const sigPtr = malloc(64);
		const pubKeyPtr = malloc(32);

		writeBytes(message, msgPtr);
		writeBytes(signature, sigPtr);
		writeBytes(publicKey, pubKeyPtr);

		const result = exports.ed25519Verify(
			msgPtr,
			message.length,
			sigPtr,
			pubKeyPtr,
		);
		return result === 0;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Derive Ed25519 public key from secret key
 * @param secretKey - 64-byte secret key
 * @returns 32-byte public key
 */
export function ed25519DerivePublicKey(secretKey: Uint8Array): Uint8Array {
	assertLength("Ed25519 secret key", secretKey, 64);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const secretPtr = malloc(64);
		const pubKeyPtr = malloc(32);

		writeBytes(secretKey, secretPtr);

		const result = exports.ed25519DerivePublicKey(secretPtr, pubKeyPtr);
		if (result !== 0) {
			throw new Error("Ed25519 public key derivation failed");
		}

		return readBytes(pubKeyPtr, 32);
	} finally {
		zeroScratch(savedOffset, memoryOffset);
		memoryOffset = savedOffset;
	}
}

/**
 * Generate Ed25519 keypair from seed
 * @param seed - 32-byte seed
 * @returns Object with secretKey (64 bytes) and publicKey (32 bytes)
 */
export function ed25519KeypairFromSeed(seed: Uint8Array): {
	secretKey: Uint8Array;
	publicKey: Uint8Array;
} {
	assertLength("Ed25519 seed", seed, 32);
	const exports = getExports();
	if (typeof exports.ed25519KeypairFromSeed === "function") {
		const savedOffset = memoryOffset;
		try {
			const seedPtr = malloc(32);
			const secretPtr = malloc(64);
			const pubKeyPtr = malloc(32);

			writeBytes(seed, seedPtr);

			const result = exports.ed25519KeypairFromSeed(
				seedPtr,
				secretPtr,
				pubKeyPtr,
			);
			if (result !== 0) {
				throw new Error("Ed25519 keypair generation failed");
			}

			return {
				secretKey: readBytes(secretPtr, 64),
				publicKey: readBytes(pubKeyPtr, 32),
			};
		} finally {
			zeroScratch(savedOffset, memoryOffset);
			memoryOffset = savedOffset;
		}
	}

	const publicKey = ed25519.getPublicKey(seed);
	const secretKey = new Uint8Array(64);
	secretKey.set(seed, 0);
	secretKey.set(publicKey, 32);
	return { secretKey, publicKey };
}

// ============================================================================
// P256 (secp256r1) Operations
// ============================================================================

/**
 * Throw unless `bytes` has exactly `expected` bytes.
 * @param name - Value name used in the error message
 * @param bytes - Input to check
 * @param expected - Required length in bytes
 */
function assertLength(name: string, bytes: Uint8Array, expected: number): void {
	if (bytes.length !== expected) {
		throw new Error(`${name} must be ${expected} bytes, got ${bytes.length}`);
	}
}

/**
 * Sign message hash with P256 private key
 * @param messageHash - 32-byte message hash
 * @param privateKey - 32-byte private key
 * @returns Signature as 64 bytes (r || s)
 */
export function p256Sign(
	messageHash: Uint8Array,
	privateKey: Uint8Array,
): Uint8Array {
	// Validate before writing: the WASM buffers are fixed-size, so a longer
	// input would overwrite adjacent allocations.
	assertLength("P256 message hash", messageHash, 32);
	assertLength("P256 private key", privateKey, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hashPtr = malloc(32);
		const keyPtr = malloc(32);
		const sigPtr = malloc(64);

		writeBytes(messageHash, hashPtr);
		writeBytes(privateKey, keyPtr);

		const result = exports.p256Sign(hashPtr, keyPtr, sigPtr);
		if (result !== 0) {
			throw new Error("P256 signing failed");
		}

		return readBytes(sigPtr, 64);
	} finally {
		zeroScratch(savedOffset, memoryOffset);
		memoryOffset = savedOffset;
	}
}

/**
 * Verify P256 signature
 * @param messageHash - 32-byte message hash
 * @param signature - 64-byte signature (r || s)
 * @param publicKey - Uncompressed public key (64 bytes)
 * @returns True if signature is valid
 */
export function p256Verify(
	messageHash: Uint8Array,
	signature: Uint8Array,
	publicKey: Uint8Array,
): boolean {
	// Validate before writing: the WASM buffers are fixed-size, so a longer
	// input would overwrite adjacent allocations.
	assertLength("P256 message hash", messageHash, 32);
	assertLength("P256 signature", signature, 64);
	assertLength("P256 public key", publicKey, 64);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const hashPtr = malloc(32);
		const sigPtr = malloc(64);
		const pubKeyPtr = malloc(64);

		writeBytes(messageHash, hashPtr);
		writeBytes(signature, sigPtr);
		writeBytes(publicKey, pubKeyPtr);

		const result = exports.p256Verify(hashPtr, sigPtr, pubKeyPtr);
		return result === 0; // Returns 0 for valid, 1 for invalid
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Derive P256 public key from private key
 * @param privateKey - 32-byte private key
 * @returns Uncompressed public key (64 bytes)
 */
export function p256DerivePublicKey(privateKey: Uint8Array): Uint8Array {
	assertLength("P256 private key", privateKey, 32);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const keyPtr = malloc(32);
		const pubKeyPtr = malloc(64);

		writeBytes(privateKey, keyPtr);

		const result = exports.p256DerivePublicKey(keyPtr, pubKeyPtr);
		if (result !== 0) {
			throw new Error("P256 public key derivation failed");
		}

		return readBytes(pubKeyPtr, 64);
	} finally {
		zeroScratch(savedOffset, memoryOffset);
		memoryOffset = savedOffset;
	}
}

/**
 * Perform P256 ECDH key exchange
 * @param privateKey - 32-byte private key
 * @param publicKey - 64-byte public key
 * @returns Shared secret (32 bytes)
 */
export function p256Ecdh(
	privateKey: Uint8Array,
	publicKey: Uint8Array,
): Uint8Array {
	assertLength("P256 private key", privateKey, 32);
	assertLength("P256 public key", publicKey, 64);
	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const privKeyPtr = malloc(32);
		const pubKeyPtr = malloc(64);
		const sharedPtr = malloc(32);

		writeBytes(privateKey, privKeyPtr);
		writeBytes(publicKey, pubKeyPtr);

		const result = exports.p256Ecdh(privKeyPtr, pubKeyPtr, sharedPtr);
		if (result !== 0) {
			throw new Error("P256 ECDH failed");
		}

		return readBytes(sharedPtr, 32);
	} finally {
		zeroScratch(savedOffset, memoryOffset);
		memoryOffset = savedOffset;
	}
}

// ============================================================================
// KZG API (EIP-4844)
// ============================================================================

/** KZG blob size in bytes (128 KB) */
export const KZG_BLOB_SIZE = 131072;
/** KZG commitment size in bytes (BLS12-381 G1 point) */
export const KZG_COMMITMENT_SIZE = 48;
/** KZG proof size in bytes (BLS12-381 G1 point) */
export const KZG_PROOF_SIZE = 48;
/** KZG field element size in bytes */
export const KZG_FIELD_ELEMENT_SIZE = 32;

let kzgInitialized = false;

/**
 * Check if KZG trusted setup is initialized
 * @returns True if initialized
 */
export function kzgIsInitialized(): boolean {
	return kzgInitialized;
}

/**
 * Load KZG trusted setup from embedded data (native builds) or fail with
 * guidance on WASM builds where the 788 KB setup is not embedded.
 *
 * Idempotent - safe to call multiple times (no-op if already loaded).
 *
 * @throws {Error} If loading fails or embedded setup is omitted in WASM
 */
export function kzgLoadTrustedSetup(): void {
	if (kzgInitialized) {
		return;
	}
	const exports = getExports();
	const result = exports.kzg_load_trusted_setup();
	if (result === ErrorCode.KZG_NOT_LOADED) {
		throw new Error(
			"KZG trusted setup is not embedded in WASM builds. Load trusted_setup.txt bytes and call kzgLoadTrustedSetupBytes(setupBytes) instead.",
		);
	}
	if (result !== 0) {
		throw new Error("Failed to load KZG trusted setup");
	}
	kzgInitialized = true;
}

/**
 * Load KZG trusted setup dynamically from raw `trusted_setup.txt` bytes.
 *
 * Idempotent - safe to call multiple times (no-op if already loaded).
 * Required for WASM builds where the 788 KB trusted setup is omitted from
 * `primitives.wasm` to keep the binary under 350 kB.
 *
 * @param setupBytes - Raw UTF-8 bytes of `trusted_setup.txt`
 * @throws {Error} If setupBytes is empty or loading fails
 */
export function kzgLoadTrustedSetupBytes(setupBytes: Uint8Array): void {
	if (kzgInitialized) {
		return;
	}
	if (!(setupBytes instanceof Uint8Array) || setupBytes.length === 0) {
		throw new Error("KZG trusted setup bytes must be a non-empty Uint8Array");
	}

	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const dataPtr = malloc(setupBytes.length);
		writeBytes(setupBytes, dataPtr);
		const result = exports.kzg_load_trusted_setup_bytes(
			dataPtr,
			setupBytes.length,
		);
		if (result !== 0) {
			throw new Error(
				`Failed to load KZG trusted setup from bytes (code: ${result})`,
			);
		}
		kzgInitialized = true;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Free KZG trusted setup resources
 *
 * Call when KZG operations are no longer needed.
 */
export function kzgFreeTrustedSetup(): void {
	// If not initialized, nothing to free
	if (!kzgInitialized) {
		return;
	}
	const exports = getExports();
	exports.kzg_free_trusted_setup();
	kzgInitialized = false;
}

/**
 * Convert a blob to its KZG commitment
 *
 * @param blob - 131072-byte blob
 * @returns 48-byte KZG commitment (BLS12-381 G1 point)
 * @throws {Error} If trusted setup not loaded or blob is invalid
 */
export function kzgBlobToCommitment(blob: Uint8Array): Uint8Array {
	if (!kzgInitialized) {
		throw new Error(
			"KZG trusted setup not initialized. Call kzgLoadTrustedSetupBytes(setupBytes) first.",
		);
	}
	if (blob.length !== KZG_BLOB_SIZE) {
		throw new Error(
			`Invalid blob length: expected ${KZG_BLOB_SIZE}, got ${blob.length}`,
		);
	}

	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const blobPtr = malloc(KZG_BLOB_SIZE);
		const outPtr = malloc(KZG_COMMITMENT_SIZE);

		writeBytes(blob, blobPtr);
		const result = exports.kzg_blob_to_commitment(blobPtr, outPtr);
		if (result !== 0) {
			throw new Error("Failed to compute KZG commitment");
		}

		return readBytes(outPtr, KZG_COMMITMENT_SIZE);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Compute KZG proof for a blob at a given point
 *
 * @param blob - 131072-byte blob
 * @param z - 32-byte field element (evaluation point)
 * @returns Object with proof (48 bytes) and y (32 bytes, evaluation result)
 * @throws {Error} If trusted setup not loaded or inputs are invalid
 */
export function kzgComputeProof(
	blob: Uint8Array,
	z: Uint8Array,
): { proof: Uint8Array; y: Uint8Array } {
	if (!kzgInitialized) {
		throw new Error(
			"KZG trusted setup not initialized. Call kzgLoadTrustedSetupBytes(setupBytes) first.",
		);
	}
	if (blob.length !== KZG_BLOB_SIZE) {
		throw new Error(
			`Invalid blob length: expected ${KZG_BLOB_SIZE}, got ${blob.length}`,
		);
	}
	if (z.length !== KZG_FIELD_ELEMENT_SIZE) {
		throw new Error(
			`Invalid z length: expected ${KZG_FIELD_ELEMENT_SIZE}, got ${z.length}`,
		);
	}

	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const blobPtr = malloc(KZG_BLOB_SIZE);
		const zPtr = malloc(KZG_FIELD_ELEMENT_SIZE);
		const proofPtr = malloc(KZG_PROOF_SIZE);
		const yPtr = malloc(KZG_FIELD_ELEMENT_SIZE);

		writeBytes(blob, blobPtr);
		writeBytes(z, zPtr);
		const result = exports.kzg_compute_proof(blobPtr, zPtr, proofPtr, yPtr);
		if (result !== 0) {
			throw new Error("Failed to compute KZG proof");
		}

		return {
			proof: readBytes(proofPtr, KZG_PROOF_SIZE),
			y: readBytes(yPtr, KZG_FIELD_ELEMENT_SIZE),
		};
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Compute KZG proof for a blob given its commitment
 *
 * @param blob - 131072-byte blob
 * @param commitment - 48-byte KZG commitment
 * @returns 48-byte KZG proof
 * @throws {Error} If trusted setup not loaded or inputs are invalid
 */
export function kzgComputeBlobProof(
	blob: Uint8Array,
	commitment: Uint8Array,
): Uint8Array {
	if (!kzgInitialized) {
		throw new Error(
			"KZG trusted setup not initialized. Call kzgLoadTrustedSetupBytes(setupBytes) first.",
		);
	}
	if (blob.length !== KZG_BLOB_SIZE) {
		throw new Error(
			`Invalid blob length: expected ${KZG_BLOB_SIZE}, got ${blob.length}`,
		);
	}
	if (commitment.length !== KZG_COMMITMENT_SIZE) {
		throw new Error(
			`Invalid commitment length: expected ${KZG_COMMITMENT_SIZE}, got ${commitment.length}`,
		);
	}

	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const blobPtr = malloc(KZG_BLOB_SIZE);
		const commitmentPtr = malloc(KZG_COMMITMENT_SIZE);
		const proofPtr = malloc(KZG_PROOF_SIZE);

		writeBytes(blob, blobPtr);
		writeBytes(commitment, commitmentPtr);
		const result = exports.kzg_compute_blob_proof(
			blobPtr,
			commitmentPtr,
			proofPtr,
		);
		if (result !== 0) {
			throw new Error("Failed to compute KZG blob proof");
		}

		return readBytes(proofPtr, KZG_PROOF_SIZE);
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Verify a KZG proof
 *
 * @param commitment - 48-byte KZG commitment
 * @param z - 32-byte field element (evaluation point)
 * @param y - 32-byte field element (claimed evaluation)
 * @param proof - 48-byte KZG proof
 * @returns True if proof is valid
 * @throws {Error} If trusted setup not loaded or inputs are invalid
 */
export function kzgVerifyProof(
	commitment: Uint8Array,
	z: Uint8Array,
	y: Uint8Array,
	proof: Uint8Array,
): boolean {
	if (!kzgInitialized) {
		throw new Error(
			"KZG trusted setup not initialized. Call kzgLoadTrustedSetupBytes(setupBytes) first.",
		);
	}
	if (commitment.length !== KZG_COMMITMENT_SIZE) {
		throw new Error(
			`Invalid commitment length: expected ${KZG_COMMITMENT_SIZE}, got ${commitment.length}`,
		);
	}
	if (z.length !== KZG_FIELD_ELEMENT_SIZE) {
		throw new Error(
			`Invalid z length: expected ${KZG_FIELD_ELEMENT_SIZE}, got ${z.length}`,
		);
	}
	if (y.length !== KZG_FIELD_ELEMENT_SIZE) {
		throw new Error(
			`Invalid y length: expected ${KZG_FIELD_ELEMENT_SIZE}, got ${y.length}`,
		);
	}
	if (proof.length !== KZG_PROOF_SIZE) {
		throw new Error(
			`Invalid proof length: expected ${KZG_PROOF_SIZE}, got ${proof.length}`,
		);
	}

	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const commitmentPtr = malloc(KZG_COMMITMENT_SIZE);
		const zPtr = malloc(KZG_FIELD_ELEMENT_SIZE);
		const yPtr = malloc(KZG_FIELD_ELEMENT_SIZE);
		const proofPtr = malloc(KZG_PROOF_SIZE);

		writeBytes(commitment, commitmentPtr);
		writeBytes(z, zPtr);
		writeBytes(y, yPtr);
		writeBytes(proof, proofPtr);

		const result = exports.kzg_verify_proof(
			commitmentPtr,
			zPtr,
			yPtr,
			proofPtr,
		);
		// Returns 1 for valid, 0 for invalid, negative for error
		if (result < 0) {
			throw new Error("KZG proof verification failed");
		}
		return result === 1;
	} finally {
		memoryOffset = savedOffset;
	}
}

/**
 * Verify a KZG blob proof
 *
 * @param blob - 131072-byte blob
 * @param commitment - 48-byte KZG commitment
 * @param proof - 48-byte KZG proof
 * @returns True if proof is valid
 * @throws {Error} If trusted setup not loaded or inputs are invalid
 */
export function kzgVerifyBlobProof(
	blob: Uint8Array,
	commitment: Uint8Array,
	proof: Uint8Array,
): boolean {
	if (!kzgInitialized) {
		throw new Error(
			"KZG trusted setup not initialized. Call kzgLoadTrustedSetupBytes(setupBytes) first.",
		);
	}
	if (blob.length !== KZG_BLOB_SIZE) {
		throw new Error(
			`Invalid blob length: expected ${KZG_BLOB_SIZE}, got ${blob.length}`,
		);
	}
	if (commitment.length !== KZG_COMMITMENT_SIZE) {
		throw new Error(
			`Invalid commitment length: expected ${KZG_COMMITMENT_SIZE}, got ${commitment.length}`,
		);
	}
	if (proof.length !== KZG_PROOF_SIZE) {
		throw new Error(
			`Invalid proof length: expected ${KZG_PROOF_SIZE}, got ${proof.length}`,
		);
	}

	const savedOffset = memoryOffset;
	try {
		const exports = getExports();
		const blobPtr = malloc(KZG_BLOB_SIZE);
		const commitmentPtr = malloc(KZG_COMMITMENT_SIZE);
		const proofPtr = malloc(KZG_PROOF_SIZE);

		writeBytes(blob, blobPtr);
		writeBytes(commitment, commitmentPtr);
		writeBytes(proof, proofPtr);

		const result = exports.kzg_verify_blob_proof(
			blobPtr,
			commitmentPtr,
			proofPtr,
		);
		// Returns 1 for valid, 0 for invalid, negative for error
		if (result < 0) {
			throw new Error("KZG blob proof verification failed");
		}
		return result === 1;
	} finally {
		memoryOffset = savedOffset;
	}
}
