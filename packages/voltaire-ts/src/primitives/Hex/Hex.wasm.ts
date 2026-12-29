/**
 * WASM implementation of hex utilities
 * Uses WebAssembly bindings to Zig implementation
 */

import * as loader from "../../wasm-loader/loader.js";
import {
	InvalidCharacterError,
	InvalidFormatError,
	OddLengthError,
} from "./errors.js";

/**
 * Convert hex string to bytes
 * @param hex - Hex string with 0x prefix
 * @returns Raw bytes
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If hex has no 0x prefix, has an odd number of digits, or contains invalid characters
 * @throws {Error} If WASM memory cannot grow to fit the string
 * @see https://voltaire.tevm.sh/primitives/hex for Hex documentation
 * @example
 * ```javascript
 * import { hexToBytes } from './primitives/Hex/Hex.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const bytes = hexToBytes('0x1234'); // Uint8Array [0x12, 0x34]
 * ```
 */
// biome-ignore lint/complexity/noExcessiveCognitiveComplexity: inherently complex algorithm
export function hexToBytes(hex: string): Uint8Array {
	try {
		return loader.hexToBytes(hex);
	} catch (e) {
		const message = e instanceof Error ? e.message : String(e);
		// Map generic errors to typed errors based on message content
		if (message.includes("prefix") || message.includes("0x")) {
			throw new InvalidFormatError(message, {
				value: hex,
				cause: e instanceof Error ? e : undefined,
			});
		}
		if (message.includes("odd") || message.includes("length")) {
			throw new OddLengthError(message, {
				value: hex,
				cause: e instanceof Error ? e : undefined,
			});
		}
		if (message.includes("character") || message.includes("invalid")) {
			throw new InvalidCharacterError(message, {
				value: hex,
				cause: e instanceof Error ? e : undefined,
			});
		}
		// Re-throw unknown errors
		throw e;
	}
}

/**
 * Convert bytes to hex string
 * @param data - Raw bytes
 * @returns Hex string with 0x prefix
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If WASM memory cannot grow to fit the data or the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/hex for Hex documentation
 * @example
 * ```javascript
 * import { bytesToHex } from './primitives/Hex/Hex.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const hex = bytesToHex(new Uint8Array([0x12, 0x34])); // "0x1234"
 * ```
 */
export function bytesToHex(data: Uint8Array): string {
	const input = new Uint8Array(data);
	return loader.bytesToHex(input);
}

// Re-export for convenience
export default {
	hexToBytes,
	bytesToHex,
};
