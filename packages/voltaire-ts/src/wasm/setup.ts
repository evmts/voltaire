/**
 * WASM Test Setup
 * Loads the WASM module before running tests
 */

import { readFile } from "node:fs/promises";
import { loadWasm } from "../wasm-loader/loader.js";

// Load WASM module before running any tests
const wasmUrl = new URL("../wasm-loader/primitives.wasm", import.meta.url);
const wasmBuffer = await readFile(wasmUrl);
await loadWasm(
	wasmBuffer.buffer.slice(
		wasmBuffer.byteOffset,
		wasmBuffer.byteOffset + wasmBuffer.byteLength,
	),
);
