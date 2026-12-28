/**
 * WASM implementation of RLP (Recursive Length Prefix) encoding
 * Uses WebAssembly bindings to Zig implementation
 */

import * as loader from "../../wasm-loader/loader.js";
import { RlpEncodingError } from "./errors.js";

/**
 * Encode bytes as RLP
 * @param data - Data to encode
 * @returns RLP-encoded bytes
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If WASM memory cannot grow to fit the data or the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/rlp for RLP documentation
 * @example
 * ```javascript
 * import { encodeBytes } from './primitives/Rlp/Rlp.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const encoded = encodeBytes(new TextEncoder().encode('dog'));
 * // Uint8Array [0x83, 0x64, 0x6f, 0x67]
 * ```
 */
export function encodeBytes(data: Uint8Array): Uint8Array {
	const input = new Uint8Array(data);
	return loader.rlpEncodeBytes(input);
}

/**
 * Encode unsigned integer (u256) as RLP
 * @param value - 32-byte big-endian u256 value
 * @returns RLP-encoded bytes
 * @throws {RlpEncodingError} If value is not exactly 32 bytes
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/rlp for RLP documentation
 * @example
 * ```javascript
 * import { encodeUint } from './primitives/Rlp/Rlp.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const value = new Uint8Array(32);
 * value[30] = 0x04; // 1024 as a big-endian u256
 * const encoded = encodeUint(value); // Uint8Array [0x82, 0x04, 0x00]
 * ```
 */
export function encodeUint(value: Uint8Array): Uint8Array {
	const input = new Uint8Array(value);
	if (input.length !== 32) {
		throw new RlpEncodingError("Value must be 32 bytes (u256)", {
			code: "RLP_INVALID_LENGTH",
			context: { expected: 32, actual: input.length },
		});
	}
	return loader.rlpEncodeUint(input);
}

/**
 * Encode unsigned integer from bigint
 *
 * Does not check the range of `value`. A negative value or a value of 2^256 or
 * more gives a wrong encoding instead of an error.
 *
 * @param value - BigInt value from 0 to 2^256 - 1
 * @returns RLP-encoded bytes
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/rlp for RLP documentation
 * @example
 * ```javascript
 * import { encodeUintFromBigInt } from './primitives/Rlp/Rlp.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const encoded = encodeUintFromBigInt(1024n); // Uint8Array [0x82, 0x04, 0x00]
 * ```
 */
export function encodeUintFromBigInt(value: bigint): Uint8Array {
	// Convert bigint to 32-byte big-endian buffer
	const hex = value.toString(16).padStart(64, "0");
	const bytes = new Uint8Array(32);
	for (let i = 0; i < 32; i++) {
		bytes[i] = Number.parseInt(hex.slice(i * 2, i * 2 + 2), 16);
	}
	return encodeUint(bytes);
}

/**
 * Convert RLP bytes to hex string
 * @param rlpData - RLP-encoded data
 * @returns Hex string with 0x prefix
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If WASM memory cannot grow to fit the data or the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/rlp for RLP documentation
 * @example
 * ```javascript
 * import { toHex } from './primitives/Rlp/Rlp.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const hex = toHex(new Uint8Array([0x83, 0x64, 0x6f, 0x67])); // "0x83646f67"
 * ```
 */
export function toHex(rlpData: Uint8Array): string {
	const input = new Uint8Array(rlpData);
	return loader.rlpToHex(input);
}

/**
 * Convert hex string to RLP bytes
 * @param hex - Hex string with 0x prefix
 * @returns RLP bytes
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If the WASM module rejects hex, for example when the 0x prefix is missing
 * @throws {Error} If WASM memory cannot grow to fit the string
 * @see https://voltaire.tevm.sh/primitives/rlp for RLP documentation
 * @example
 * ```javascript
 * import { fromHex } from './primitives/Rlp/Rlp.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const rlp = fromHex('0x83646f67'); // Uint8Array [0x83, 0x64, 0x6f, 0x67]
 * ```
 */
export function fromHex(hex: string): Uint8Array {
	return loader.rlpFromHex(hex);
}

// Re-export for convenience
export default {
	encodeBytes,
	encodeUint,
	encodeUintFromBigInt,
	toHex,
	fromHex,
};
