/**
 * WASM implementation of hash algorithms
 * Uses WebAssembly bindings to Zig implementation
 */

import * as loader from "../../wasm-loader/loader.js";

/**
 * Compute SHA-256 hash
 * @param data - Input data (string or Uint8Array)
 * @returns 32-byte SHA-256 hash
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If WASM memory cannot grow to fit the data or the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
 * @example
 * ```javascript
 * import { sha256 } from './primitives/Hash/Hash.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const fromString = sha256('hello'); // Hashes the UTF-8 bytes
 * const fromBytes = sha256(new Uint8Array([1, 2, 3]));
 * ```
 */
export function sha256(data: string | Uint8Array): Uint8Array {
	const input =
		typeof data === "string"
			? new TextEncoder().encode(data)
			: new Uint8Array(data);

	return loader.sha256(input);
}

/**
 * Compute RIPEMD-160 hash
 * @param data - Input data (string or Uint8Array)
 * @returns 20-byte RIPEMD-160 hash
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If WASM memory cannot grow to fit the data or the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
 * @example
 * ```javascript
 * import { ripemd160 } from './primitives/Hash/Hash.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const fromString = ripemd160('hello'); // Hashes the UTF-8 bytes
 * const fromBytes = ripemd160(new Uint8Array([1, 2, 3]));
 * ```
 */
export function ripemd160(data: string | Uint8Array): Uint8Array {
	const input =
		typeof data === "string"
			? new TextEncoder().encode(data)
			: new Uint8Array(data);

	return loader.ripemd160(input);
}

/**
 * Compute BLAKE2b hash
 * @param data - Input data (string or Uint8Array)
 * @returns 64-byte BLAKE2b hash
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If WASM memory cannot grow to fit the data or the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
 * @example
 * ```javascript
 * import { blake2b } from './primitives/Hash/Hash.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const fromString = blake2b('hello'); // Hashes the UTF-8 bytes
 * const fromBytes = blake2b(new Uint8Array([1, 2, 3]));
 * ```
 */
export function blake2b(data: string | Uint8Array): Uint8Array {
	const input =
		typeof data === "string"
			? new TextEncoder().encode(data)
			: new Uint8Array(data);

	return loader.blake2b(input);
}

/**
 * Compute Solidity-style Keccak-256 hash of tightly packed data
 * @param packedData - Pre-packed data bytes
 * @returns 32-byte Keccak-256 hash
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If WASM memory cannot grow to fit the data or the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
 * @example
 * ```javascript
 * import { solidityKeccak256 } from './primitives/Hash/Hash.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * // abi.encodePacked(uint8(1), uint16(2))
 * const packed = new Uint8Array([0x01, 0x00, 0x02]);
 * const hash = solidityKeccak256(packed);
 * ```
 */
export function solidityKeccak256(packedData: Uint8Array): Uint8Array {
	const input = new Uint8Array(packedData);

	return loader.solidityKeccak256(input);
}

/**
 * Compute Solidity-style SHA-256 hash of tightly packed data
 * @param packedData - Pre-packed data bytes
 * @returns 32-byte SHA-256 hash
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If WASM memory cannot grow to fit the data or the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/hash for Hash documentation
 * @example
 * ```javascript
 * import { soliditySha256 } from './primitives/Hash/Hash.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * // abi.encodePacked(uint8(1), uint16(2))
 * const packed = new Uint8Array([0x01, 0x00, 0x02]);
 * const hash = soliditySha256(packed);
 * ```
 */
export function soliditySha256(packedData: Uint8Array): Uint8Array {
	const input = new Uint8Array(packedData);

	return loader.soliditySha256(input);
}

// Re-export for convenience
export default {
	sha256,
	ripemd160,
	blake2b,
	solidityKeccak256,
	soliditySha256,
};
