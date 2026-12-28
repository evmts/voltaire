/**
 * WASM loader for fork StateManager + Blockchain modules
 * Provides JS-friendly wrappers around Zig C-API exports.
 */

import type { BlockchainFFIExports } from "../blockchain/Blockchain/index.js";
import type { StateManagerFFIExports } from "../state-manager/StateManager/index.js";
import { createScratch, scratchAlloc } from "../wasm-loader/scratch.js";

type WasmModule = {
	exports: Record<string, unknown>;
	memory: WebAssembly.Memory;
	reset: () => void;
	alloc: (size: number) => number;
	writeBytes: (bytes: Uint8Array) => number;
	writeCString: (value: string) => number;
	readBytes: (ptr: number, len: number) => Uint8Array;
	readU32: (ptr: number) => number;
	readU64: (ptr: number) => bigint;
};

type WasmStateManagerExports = {
	state_manager_create: () => number;
	state_manager_create_with_fork: (forkBackend: number) => number;
	state_manager_destroy: (handle: number) => void;
	fork_backend_create: (
		rpcClientPtr: number,
		vtablePtr: number,
		blockTagPtr: number,
		maxCacheSize: number,
	) => number;
	fork_backend_destroy: (handle: number) => void;
	fork_backend_clear_cache: (handle: number) => void;
	fork_backend_next_request: (
		handle: number,
		outRequestId: number,
		outMethod: number,
		methodBufLen: number,
		outMethodLen: number,
		outParams: number,
		paramsBufLen: number,
		outParamsLen: number,
	) => number;
	fork_backend_continue: (
		handle: number,
		requestId: bigint,
		responsePtr: number,
		responseLen: number,
	) => number;
	state_manager_get_balance_sync: (
		handle: number,
		addressPtr: number,
		outPtr: number,
		bufferLen: number,
	) => number;
	state_manager_set_balance: (
		handle: number,
		addressPtr: number,
		balancePtr: number,
	) => number;
	state_manager_get_nonce_sync: (
		handle: number,
		addressPtr: number,
		outNoncePtr: number,
	) => number;
	state_manager_set_nonce: (
		handle: number,
		addressPtr: number,
		nonce: bigint,
	) => number;
	state_manager_get_storage_sync: (
		handle: number,
		addressPtr: number,
		slotPtr: number,
		outPtr: number,
		bufferLen: number,
	) => number;
	state_manager_set_storage: (
		handle: number,
		addressPtr: number,
		slotPtr: number,
		valuePtr: number,
	) => number;
	state_manager_get_code_len_sync: (
		handle: number,
		addressPtr: number,
		outLenPtr: number,
	) => number;
	state_manager_get_code_sync: (
		handle: number,
		addressPtr: number,
		outPtr: number,
		bufferLen: number,
	) => number;
	state_manager_set_code: (
		handle: number,
		addressPtr: number,
		codePtr: number,
		codeLen: number,
	) => number;
	state_manager_checkpoint: (handle: number) => number;
	state_manager_revert: (handle: number) => void;
	state_manager_commit: (handle: number) => void;
	state_manager_snapshot: (handle: number, outSnapshotId: number) => number;
	state_manager_revert_to_snapshot: (
		handle: number,
		snapshotId: bigint,
	) => number;
	state_manager_clear_caches: (handle: number) => number;
	state_manager_clear_fork_cache: (handle: number) => void;
};

type WasmBlockchainExports = {
	blockchain_create: () => number;
	blockchain_create_with_fork: (forkCache: number) => number;
	blockchain_destroy: (handle: number) => void;
	fork_block_cache_create: (
		rpcContext: number,
		vtableFetchByNumber: number,
		vtableFetchByHash: number,
		forkBlockNumber: bigint,
	) => number;
	fork_block_cache_destroy: (handle: number) => void;
	fork_block_cache_next_request: (
		handle: number,
		outRequestId: number,
		outMethod: number,
		methodBufLen: number,
		outMethodLen: number,
		outParams: number,
		paramsBufLen: number,
		outParamsLen: number,
	) => number;
	fork_block_cache_continue: (
		handle: number,
		requestId: bigint,
		responsePtr: number,
		responseLen: number,
	) => number;
	blockchain_get_block_by_hash: (
		handle: number,
		hashPtr: number,
		outPtr: number,
	) => number;
	blockchain_get_block_by_number: (
		handle: number,
		blockNumber: bigint,
		outPtr: number,
	) => number;
	blockchain_get_canonical_hash: (
		handle: number,
		blockNumber: bigint,
		outPtr: number,
	) => number;
	blockchain_get_head_block_number: (handle: number, outPtr: number) => number;
	blockchain_put_block: (handle: number, blockPtr: number) => number;
	blockchain_set_canonical_head: (handle: number, hashPtr: number) => number;
	blockchain_has_block: (handle: number, hashPtr: number) => number;
	blockchain_local_block_count: (handle: number) => number | bigint;
	blockchain_orphan_count: (handle: number) => number | bigint;
	blockchain_canonical_chain_length: (handle: number) => number | bigint;
	blockchain_is_fork_block: (handle: number, blockNumber: bigint) => number;
};

const DEFAULT_STATE_MANAGER_WASM = new URL(
	"../../wasm/state-manager.wasm",
	import.meta.url,
);
const DEFAULT_BLOCKCHAIN_WASM = new URL(
	"../../wasm/blockchain.wasm",
	import.meta.url,
);

let cachedStateManager: WasmModule | null = null;
let cachedBlockchain: WasmModule | null = null;

const textEncoder = new TextEncoder();

async function loadWasmBytes(
	wasmPath: string | URL | ArrayBuffer,
): Promise<ArrayBuffer> {
	if (wasmPath instanceof ArrayBuffer) {
		return wasmPath;
	}

	const path =
		wasmPath instanceof URL ? wasmPath : new URL(wasmPath, import.meta.url);

	if (path.protocol === "file:") {
		try {
			const { readFile } = await import("node:fs/promises");
			const fileBuffer = await readFile(path);
			return fileBuffer.buffer.slice(
				fileBuffer.byteOffset,
				fileBuffer.byteOffset + fileBuffer.byteLength,
			);
		} catch {
			// Fall through to fetch for non-node environments.
		}
	}

	const response = await fetch(path);
	if (!response.ok) {
		throw new Error(
			`Failed to fetch WASM module from ${path.toString()}: ${response.status} ${response.statusText}`,
		);
	}
	return await response.arrayBuffer();
}

function createWasmModule(instance: WebAssembly.Instance): WasmModule {
	const exports = instance.exports as Record<string, unknown>;
	const memory = exports.memory as WebAssembly.Memory;
	if (!(memory instanceof WebAssembly.Memory)) {
		throw new Error("WASM module does not export memory");
	}
	// The module owns its initial memory (stack, static data, heap); JS
	// scratch lives strictly above it. See wasm-loader/scratch.ts.
	const scratch = createScratch(memory);
	let offset = scratch.base;

	const alloc = (size: number) => {
		const { ptr, next } = scratchAlloc(scratch, offset, size);
		offset = next;
		return ptr;
	};

	const writeBytes = (bytes: Uint8Array) => {
		const ptr = alloc(bytes.length);
		new Uint8Array(memory.buffer, ptr, bytes.length).set(bytes);
		return ptr;
	};

	const writeCString = (value: string) => {
		const encoded = textEncoder.encode(`${value}\0`);
		return writeBytes(encoded);
	};

	const readBytes = (ptr: number, len: number) => {
		if (ptr < 0 || len < 0 || ptr + len > memory.buffer.byteLength) {
			throw new Error(
				`WASM readBytes out of bounds: ptr=${ptr}, len=${len}, size=${memory.buffer.byteLength}`,
			);
		}
		return new Uint8Array(memory.buffer.slice(ptr, ptr + len));
	};

	const readU32 = (ptr: number) => {
		const view = new DataView(memory.buffer);
		return view.getUint32(ptr, true);
	};

	const readU64 = (ptr: number) => {
		const view = new DataView(memory.buffer);
		return view.getBigUint64(ptr, true);
	};

	return {
		exports,
		memory,
		reset: () => {
			offset = scratch.base;
		},
		alloc,
		writeBytes,
		writeCString,
		readBytes,
		readU32,
		readU64,
	};
}

function writeWasiZeroPair(
	mem: WebAssembly.Memory | null,
	ptrA: number,
	ptrB: number,
): number {
	if (!mem) return -1;
	const view = new DataView(mem.buffer);
	view.setUint32(ptrA, 0, true);
	view.setUint32(ptrB, 0, true);
	return 0;
}

function sumWasiIovs(
	mem: WebAssembly.Memory | null,
	iovs: number,
	iovsLen: number,
	nwritten: number,
): number {
	if (!mem) return -1;
	const view = new DataView(mem.buffer);
	let bytes = 0;
	for (let i = 0; i < iovsLen; i++) {
		bytes += view.getUint32(iovs + i * 8 + 4, true);
	}
	view.setUint32(nwritten, bytes, true);
	return 0;
}

function fillWasiRandom(
	mem: WebAssembly.Memory | null,
	buf: number,
	len: number,
): number {
	if (!mem) return -1;
	const view = new Uint8Array(mem.buffer, buf, len);
	if (typeof globalThis.crypto?.getRandomValues === "function") {
		globalThis.crypto.getRandomValues(view);
		return 0;
	}
	throw new Error(
		"No secure random source available for WASI random_get (globalThis.crypto.getRandomValues required)",
	);
}

function createWasiShim(getMemory: () => WebAssembly.Memory | null) {
	const writeZero = (ptr: number) => {
		const mem = getMemory();
		if (!mem) return -1;
		new DataView(mem.buffer).setUint32(ptr, 0, true);
		return 0;
	};
	const noop = () => 0;
	const nosys = () => 52;
	return {
		args_get: noop,
		args_sizes_get: (a: number, b: number) =>
			writeWasiZeroPair(getMemory(), a, b),
		environ_get: noop,
		environ_sizes_get: (a: number, b: number) =>
			writeWasiZeroPair(getMemory(), a, b),
		fd_write: (_fd: number, iovs: number, len: number, nw: number) =>
			sumWasiIovs(getMemory(), iovs, len, nw),
		fd_pwrite: (
			_fd: number,
			iovs: number,
			len: number,
			_off: bigint | number,
			nw: number,
		) => sumWasiIovs(getMemory(), iovs, len, nw),
		fd_read: (_fd: number, _i: number, _l: number, nr: number) => writeZero(nr),
		fd_pread: (
			_fd: number,
			_i: number,
			_l: number,
			_o: bigint | number,
			nr: number,
		) => writeZero(nr),
		fd_close: noop,
		fd_seek: noop,
		fd_fdstat_get: noop,
		fd_filestat_get: noop,
		fd_prestat_get: noop,
		fd_prestat_dir_name: noop,
		fd_datasync: noop,
		fd_sync: noop,
		fd_advise: noop,
		fd_allocate: noop,
		fd_fdstat_set_flags: noop,
		fd_fdstat_set_rights: noop,
		fd_filestat_set_size: noop,
		fd_filestat_set_times: noop,
		fd_readdir: noop,
		fd_renumber: noop,
		fd_tell: noop,
		clock_res_get: (_id: number, resPtr: number) => {
			const mem = getMemory();
			if (!mem) return -1;
			new DataView(mem.buffer).setBigUint64(resPtr, 1_000_000n, true);
			return 0;
		},
		clock_time_get: (_id: number, _p: bigint, timePtr: number) => {
			const mem = getMemory();
			if (!mem) return -1;
			if (typeof timePtr === "number") {
				new DataView(mem.buffer).setBigUint64(
					timePtr,
					BigInt(Date.now()) * 1_000_000n,
					true,
				);
			}
			return 0;
		},
		random_get: (buf: number, len: number) =>
			fillWasiRandom(getMemory(), buf, len),
		proc_exit: (code: number): never => {
			throw new Error(`WASI proc_exit(${code})`);
		},
		sched_yield: noop,
		poll_oneoff: noop,
		path_open: noop,
		path_filestat_get: noop,
		path_readlink: noop,
		path_create_directory: noop,
		path_filestat_set_times: noop,
		path_link: noop,
		path_remove_directory: noop,
		path_rename: noop,
		path_symlink: noop,
		path_unlink_file: noop,
		sock_accept: nosys,
		sock_recv: nosys,
		sock_send: nosys,
		sock_shutdown: nosys,
	};
}

async function instantiateWasm(
	wasmPath: string | URL | ArrayBuffer,
): Promise<WasmModule> {
	const wasmBytes = await loadWasmBytes(wasmPath);
	let wasmMemory: WebAssembly.Memory | null = null;
	const importObject = {
		wasi_snapshot_preview1: createWasiShim(() => wasmMemory),
		env: {},
	};
	const wasmModule = await WebAssembly.instantiate(wasmBytes, importObject);
	const module = createWasmModule(wasmModule.instance);
	wasmMemory = module.memory;
	return module;
}

function readForkNextRequest(
	module: WasmModule,
	nextRequestFn: (
		handle: number,
		requestIdPtr: number,
		methodPtr: number,
		methodBufLen: number,
		methodLenPtr: number,
		paramsPtr: number,
		paramsBufLen: number,
		paramsLenPtr: number,
	) => number,
	handle: bigint,
	outRequestId: BigUint64Array,
	outMethod: Uint8Array,
	methodBufLen: number,
	outMethodLen: BigUint64Array,
	outParams: Uint8Array,
	paramsBufLen: number,
	outParamsLen: BigUint64Array,
): number {
	module.reset();
	const methodPtr = module.alloc(methodBufLen);
	const paramsPtr = module.alloc(paramsBufLen);
	const methodLenPtr = module.alloc(4);
	const paramsLenPtr = module.alloc(4);
	const requestIdPtr = module.alloc(8);

	const result = nextRequestFn(
		Number(handle),
		requestIdPtr,
		methodPtr,
		methodBufLen,
		methodLenPtr,
		paramsPtr,
		paramsBufLen,
		paramsLenPtr,
	);
	if (result !== 0) {
		return result;
	}

	const methodLen = module.readU32(methodLenPtr);
	const paramsLen = module.readU32(paramsLenPtr);
	outMethodLen[0] = BigInt(methodLen);
	outParamsLen[0] = BigInt(paramsLen);
	outRequestId[0] = module.readU64(requestIdPtr);

	if (methodLen > 0) {
		const copyLen = Math.min(methodLen, methodBufLen, outMethod.length);
		outMethod.set(module.readBytes(methodPtr, copyLen));
	}
	if (paramsLen > 0) {
		const copyLen = Math.min(paramsLen, paramsBufLen, outParams.length);
		outParams.set(module.readBytes(paramsPtr, copyLen));
	}
	return result;
}

function createStateManagerCoreExports(
	module: WasmModule,
	exp: WasmStateManagerExports,
	writeCStringArg: (value: string | Uint8Array) => number,
) {
	return {
		state_manager_create: () => {
			module.reset();
			const handle = exp.state_manager_create();
			return handle ? BigInt(handle) : null;
		},
		state_manager_create_with_fork: (forkBackend: bigint) => {
			module.reset();
			const handle = exp.state_manager_create_with_fork(Number(forkBackend));
			return handle ? BigInt(handle) : null;
		},
		state_manager_destroy: (handle: bigint) => {
			module.reset();
			exp.state_manager_destroy(Number(handle));
		},
		fork_backend_create: (
			rpcClientPtr: bigint,
			vtablePtr: bigint,
			blockTag: string | Uint8Array,
			maxCacheSize: number,
		) => {
			module.reset();
			const blockTagPtr = writeCStringArg(blockTag);
			const handle = exp.fork_backend_create(
				Number(rpcClientPtr),
				Number(vtablePtr),
				blockTagPtr,
				maxCacheSize,
			);
			return handle ? BigInt(handle) : null;
		},
		fork_backend_destroy: (handle: bigint) => {
			module.reset();
			exp.fork_backend_destroy(Number(handle));
		},
		fork_backend_clear_cache: (handle: bigint) => {
			module.reset();
			exp.fork_backend_clear_cache(Number(handle));
		},
		fork_backend_next_request: (
			handle: bigint,
			outRequestId: BigUint64Array,
			outMethod: Uint8Array,
			methodBufLen: number,
			outMethodLen: BigUint64Array,
			outParams: Uint8Array,
			paramsBufLen: number,
			outParamsLen: BigUint64Array,
		) =>
			readForkNextRequest(
				module,
				exp.fork_backend_next_request,
				handle,
				outRequestId,
				outMethod,
				methodBufLen,
				outMethodLen,
				outParams,
				paramsBufLen,
				outParamsLen,
			),
		fork_backend_continue: (
			handle: bigint,
			requestId: bigint,
			responsePtr: Uint8Array,
			responseLen: number,
		) => {
			module.reset();
			const respPtr = module.writeBytes(responsePtr);
			return exp.fork_backend_continue(
				Number(handle),
				BigInt(requestId),
				respPtr,
				responseLen,
			);
		},
	};
}

function createStateManagerAccountExports(
	module: WasmModule,
	exp: WasmStateManagerExports,
	writeCStringArg: (value: string | Uint8Array) => number,
) {
	return {
		state_manager_get_balance_sync: (
			handle: bigint,
			addressHex: string | Uint8Array,
			outBuffer: Uint8Array,
			bufferLen: number,
		) => {
			module.reset();
			const addrPtr = writeCStringArg(addressHex);
			const outPtr = module.alloc(bufferLen);
			const result = exp.state_manager_get_balance_sync(
				Number(handle),
				addrPtr,
				outPtr,
				bufferLen,
			);
			if (result === 0) outBuffer.set(module.readBytes(outPtr, bufferLen));
			return result;
		},
		state_manager_set_balance: (
			handle: bigint,
			addressHex: string | Uint8Array,
			balanceHex: string | Uint8Array,
		) => {
			module.reset();
			return exp.state_manager_set_balance(
				Number(handle),
				writeCStringArg(addressHex),
				writeCStringArg(balanceHex),
			);
		},
		state_manager_get_nonce_sync: (
			handle: bigint,
			addressHex: string | Uint8Array,
			outNonce: BigUint64Array,
		) => {
			module.reset();
			const addrPtr = writeCStringArg(addressHex);
			const outPtr = module.alloc(8);
			const result = exp.state_manager_get_nonce_sync(
				Number(handle),
				addrPtr,
				outPtr,
			);
			if (result === 0) outNonce[0] = module.readU64(outPtr);
			return result;
		},
		state_manager_set_nonce: (
			handle: bigint,
			addressHex: string | Uint8Array,
			nonce: bigint,
		) => {
			module.reset();
			return exp.state_manager_set_nonce(
				Number(handle),
				writeCStringArg(addressHex),
				BigInt(nonce),
			);
		},
		state_manager_get_storage_sync: (
			handle: bigint,
			addressHex: string | Uint8Array,
			slotHex: string | Uint8Array,
			outBuffer: Uint8Array,
			bufferLen: number,
		) => {
			module.reset();
			const addrPtr = writeCStringArg(addressHex);
			const slotPtr = writeCStringArg(slotHex);
			const outPtr = module.alloc(bufferLen);
			const result = exp.state_manager_get_storage_sync(
				Number(handle),
				addrPtr,
				slotPtr,
				outPtr,
				bufferLen,
			);
			if (result === 0) outBuffer.set(module.readBytes(outPtr, bufferLen));
			return result;
		},
		state_manager_set_storage: (
			handle: bigint,
			addressHex: string | Uint8Array,
			slotHex: string | Uint8Array,
			valueHex: string | Uint8Array,
		) => {
			module.reset();
			return exp.state_manager_set_storage(
				Number(handle),
				writeCStringArg(addressHex),
				writeCStringArg(slotHex),
				writeCStringArg(valueHex),
			);
		},
	};
}

function createStateManagerCodeAndLifecycleExports(
	module: WasmModule,
	exp: WasmStateManagerExports,
	writeCStringArg: (value: string | Uint8Array) => number,
) {
	return {
		state_manager_get_code_len_sync: (
			handle: bigint,
			addressHex: string | Uint8Array,
			outLen: BigUint64Array,
		) => {
			module.reset();
			const addrPtr = writeCStringArg(addressHex);
			const outPtr = module.alloc(4);
			const result = exp.state_manager_get_code_len_sync(
				Number(handle),
				addrPtr,
				outPtr,
			);
			if (result === 0) outLen[0] = BigInt(module.readU32(outPtr));
			return result;
		},
		state_manager_get_code_sync: (
			handle: bigint,
			addressHex: string | Uint8Array,
			outBuffer: Uint8Array,
			bufferLen: number,
		) => {
			module.reset();
			const addrPtr = writeCStringArg(addressHex);
			const outPtr = module.alloc(bufferLen);
			const result = exp.state_manager_get_code_sync(
				Number(handle),
				addrPtr,
				outPtr,
				bufferLen,
			);
			if (result === 0) outBuffer.set(module.readBytes(outPtr, bufferLen));
			return result;
		},
		state_manager_set_code: (
			handle: bigint,
			addressHex: string | Uint8Array,
			codePtr: Uint8Array,
			codeLen: number,
		) => {
			module.reset();
			const addrPtr = writeCStringArg(addressHex);
			const codePtrWasm = module.writeBytes(codePtr.subarray(0, codeLen));
			return exp.state_manager_set_code(
				Number(handle),
				addrPtr,
				codePtrWasm,
				codeLen,
			);
		},
		state_manager_checkpoint: (handle: bigint) => {
			module.reset();
			return exp.state_manager_checkpoint(Number(handle));
		},
		state_manager_revert: (handle: bigint) => {
			module.reset();
			exp.state_manager_revert(Number(handle));
		},
		state_manager_commit: (handle: bigint) => {
			module.reset();
			exp.state_manager_commit(Number(handle));
		},
		state_manager_snapshot: (handle: bigint, outSnapshotId: BigUint64Array) => {
			module.reset();
			const outPtr = module.alloc(8);
			const result = exp.state_manager_snapshot(Number(handle), outPtr);
			if (result === 0) outSnapshotId[0] = module.readU64(outPtr);
			return result;
		},
		state_manager_revert_to_snapshot: (handle: bigint, snapshotId: bigint) => {
			module.reset();
			return exp.state_manager_revert_to_snapshot(
				Number(handle),
				BigInt(snapshotId),
			);
		},
		state_manager_clear_caches: (handle: bigint) => {
			module.reset();
			return exp.state_manager_clear_caches(Number(handle));
		},
		state_manager_clear_fork_cache: (handle: bigint) => {
			module.reset();
			exp.state_manager_clear_fork_cache(Number(handle));
		},
	};
}

function createStateManagerExports(module: WasmModule): StateManagerFFIExports {
	const exp = module.exports as unknown as WasmStateManagerExports;
	const writeCStringArg = (value: string | Uint8Array) =>
		value instanceof Uint8Array
			? module.writeBytes(value)
			: module.writeCString(value);

	return {
		...createStateManagerCoreExports(module, exp, writeCStringArg),
		...createStateManagerAccountExports(module, exp, writeCStringArg),
		...createStateManagerCodeAndLifecycleExports(module, exp, writeCStringArg),
	};
}

function createBlockchainCoreExports(
	module: WasmModule,
	exp: WasmBlockchainExports,
) {
	return {
		blockchain_create: () => {
			module.reset();
			const handle = exp.blockchain_create();
			return handle ? BigInt(handle) : null;
		},
		blockchain_create_with_fork: (forkCache: bigint) => {
			module.reset();
			const handle = exp.blockchain_create_with_fork(Number(forkCache));
			return handle ? BigInt(handle) : null;
		},
		blockchain_destroy: (handle: bigint) => {
			module.reset();
			exp.blockchain_destroy(Number(handle));
		},
		fork_block_cache_create: (
			rpcContext: bigint,
			vtableFetchByNumber: bigint,
			vtableFetchByHash: bigint,
			forkBlockNumber: bigint,
		) => {
			module.reset();
			const handle = exp.fork_block_cache_create(
				Number(rpcContext),
				Number(vtableFetchByNumber),
				Number(vtableFetchByHash),
				BigInt(forkBlockNumber),
			);
			return handle ? BigInt(handle) : null;
		},
		fork_block_cache_destroy: (handle: bigint) => {
			module.reset();
			exp.fork_block_cache_destroy(Number(handle));
		},
		fork_block_cache_next_request: (
			handle: bigint,
			outRequestId: BigUint64Array,
			outMethod: Uint8Array,
			methodBufLen: number,
			outMethodLen: BigUint64Array,
			outParams: Uint8Array,
			paramsBufLen: number,
			outParamsLen: BigUint64Array,
		) =>
			readForkNextRequest(
				module,
				exp.fork_block_cache_next_request,
				handle,
				outRequestId,
				outMethod,
				methodBufLen,
				outMethodLen,
				outParams,
				paramsBufLen,
				outParamsLen,
			),
		fork_block_cache_continue: (
			handle: bigint,
			requestId: bigint,
			responsePtr: Uint8Array,
			responseLen: number,
		) => {
			module.reset();
			const respPtr = module.writeBytes(responsePtr);
			return exp.fork_block_cache_continue(
				Number(handle),
				BigInt(requestId),
				respPtr,
				responseLen,
			);
		},
	};
}

function createBlockchainQueryExports(
	module: WasmModule,
	exp: WasmBlockchainExports,
) {
	return {
		blockchain_get_block_by_hash: (
			handle: bigint,
			blockHashPtr: Uint8Array,
			outBlockData: Uint8Array,
		) => {
			module.reset();
			const hashPtr = module.writeBytes(blockHashPtr);
			const outPtr = module.alloc(outBlockData.length);
			const result = exp.blockchain_get_block_by_hash(
				Number(handle),
				hashPtr,
				outPtr,
			);
			if (result === 0)
				outBlockData.set(module.readBytes(outPtr, outBlockData.length));
			return result;
		},
		blockchain_get_block_by_number: (
			handle: bigint,
			number: bigint,
			outBlockData: Uint8Array,
		) => {
			module.reset();
			const outPtr = module.alloc(outBlockData.length);
			const result = exp.blockchain_get_block_by_number(
				Number(handle),
				BigInt(number),
				outPtr,
			);
			if (result === 0)
				outBlockData.set(module.readBytes(outPtr, outBlockData.length));
			return result;
		},
		blockchain_get_canonical_hash: (
			handle: bigint,
			number: bigint,
			outHash: Uint8Array,
		) => {
			module.reset();
			const outPtr = module.alloc(outHash.length);
			const result = exp.blockchain_get_canonical_hash(
				Number(handle),
				BigInt(number),
				outPtr,
			);
			if (result === 0) outHash.set(module.readBytes(outPtr, outHash.length));
			return result;
		},
		blockchain_get_head_block_number: (
			handle: bigint,
			outNumber: BigUint64Array,
		) => {
			module.reset();
			const outPtr = module.alloc(8);
			const result = exp.blockchain_get_head_block_number(
				Number(handle),
				outPtr,
			);
			if (result === 0) outNumber[0] = module.readU64(outPtr);
			return result;
		},
		blockchain_put_block: (handle: bigint, blockData: Uint8Array) => {
			module.reset();
			return exp.blockchain_put_block(
				Number(handle),
				module.writeBytes(blockData),
			);
		},
		blockchain_set_canonical_head: (
			handle: bigint,
			blockHashPtr: Uint8Array,
		) => {
			module.reset();
			return exp.blockchain_set_canonical_head(
				Number(handle),
				module.writeBytes(blockHashPtr),
			);
		},
		blockchain_has_block: (handle: bigint, blockHashPtr: Uint8Array) => {
			module.reset();
			return (
				exp.blockchain_has_block(
					Number(handle),
					module.writeBytes(blockHashPtr),
				) !== 0
			);
		},
		blockchain_local_block_count: (handle: bigint) => {
			module.reset();
			return Number(exp.blockchain_local_block_count(Number(handle)));
		},
		blockchain_orphan_count: (handle: bigint) => {
			module.reset();
			return Number(exp.blockchain_orphan_count(Number(handle)));
		},
		blockchain_canonical_chain_length: (handle: bigint) => {
			module.reset();
			return Number(exp.blockchain_canonical_chain_length(Number(handle)));
		},
		blockchain_is_fork_block: (handle: bigint, number: bigint) => {
			module.reset();
			return exp.blockchain_is_fork_block(Number(handle), BigInt(number)) !== 0;
		},
	};
}

function createBlockchainExports(module: WasmModule): BlockchainFFIExports {
	const exp = module.exports as unknown as WasmBlockchainExports;
	return {
		...createBlockchainCoreExports(module, exp),
		...createBlockchainQueryExports(module, exp),
	};
}

export async function loadForkWasm(options?: {
	stateManagerWasm?: string | URL | ArrayBuffer;
	blockchainWasm?: string | URL | ArrayBuffer;
}): Promise<{
	stateManager: StateManagerFFIExports;
	blockchain: BlockchainFFIExports;
}> {
	if (!cachedStateManager) {
		const path = options?.stateManagerWasm ?? DEFAULT_STATE_MANAGER_WASM;
		cachedStateManager = await instantiateWasm(path);
	}
	if (!cachedBlockchain) {
		const path = options?.blockchainWasm ?? DEFAULT_BLOCKCHAIN_WASM;
		cachedBlockchain = await instantiateWasm(path);
	}

	return {
		stateManager: createStateManagerExports(cachedStateManager),
		blockchain: createBlockchainExports(cachedBlockchain),
	};
}
