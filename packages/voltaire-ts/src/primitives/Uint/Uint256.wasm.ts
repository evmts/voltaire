/**
 * WASM implementation of U256 operations
 * Uses WebAssembly bindings to Zig implementation
 */

import * as loader from "../../wasm-loader/loader.js";
import {
	UintInvalidLengthError,
	UintNegativeError,
	UintOverflowError,
} from "./errors.js";

/**
 * Convert hex string to U256 (32-byte big-endian)
 * @param hex - Hex string with 0x prefix
 * @returns 32-byte U256 value
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If the WASM module rejects hex, for example when the 0x prefix is missing
 * @throws {Error} If WASM memory cannot grow to fit the string
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @example
 * ```javascript
 * import { u256FromHex } from './primitives/Uint/Uint256.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const value = u256FromHex('0xff'); // 32 bytes, the last byte is 0xff
 * ```
 */
export function u256FromHex(hex: string): Uint8Array {
	return loader.u256FromHex(hex);
}

/**
 * Convert U256 to hex string
 * @param value - 32-byte U256 value (big-endian)
 * @returns Hex string with 0x prefix
 * @throws {UintInvalidLengthError} If value is not 32 bytes
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @example
 * ```javascript
 * import { u256ToHex } from './primitives/Uint/Uint256.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const hex = u256ToHex(new Uint8Array(32)); // "0x" followed by 64 zeros
 * ```
 */
export function u256ToHex(value: Uint8Array): string {
	if (value.length !== 32) {
		throw new UintInvalidLengthError("U256 value must be 32 bytes", {
			value,
			expected: "32 bytes",
			context: { actualLength: value.length },
		});
	}
	return loader.u256ToHex(value);
}

/**
 * Convert bigint to U256 bytes
 * @param value - BigInt value
 * @returns 32-byte U256 value
 * @throws {UintNegativeError} If value is negative
 * @throws {UintOverflowError} If value exceeds maximum
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @example
 * ```javascript
 * import { u256FromBigInt } from './primitives/Uint/Uint256.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const value = u256FromBigInt(255n); // 32 bytes, the last byte is 0xff
 * ```
 */
export function u256FromBigInt(value: bigint): Uint8Array {
	if (value < 0n) {
		throw new UintNegativeError("U256 cannot be negative", {
			value,
		});
	}
	if (value >= 2n ** 256n) {
		throw new UintOverflowError("Value exceeds U256 maximum", {
			value,
			context: { max: 2n ** 256n - 1n },
		});
	}

	// Convert bigint to hex and pad to 64 chars (32 bytes)
	const hex = `0x${value.toString(16).padStart(64, "0")}`;
	return u256FromHex(hex);
}

/**
 * Convert U256 bytes to bigint
 * @param value - 32-byte U256 value
 * @returns BigInt value
 * @throws {UintInvalidLengthError} If value is not 32 bytes
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/uint for Uint documentation
 * @example
 * ```javascript
 * import { u256ToBigInt } from './primitives/Uint/Uint256.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const bytes = new Uint8Array(32);
 * bytes[31] = 255;
 * const value = u256ToBigInt(bytes); // 255n
 * ```
 */
export function u256ToBigInt(value: Uint8Array): bigint {
	if (value.length !== 32) {
		throw new UintInvalidLengthError("U256 value must be 32 bytes", {
			value,
			expected: "32 bytes",
			context: { actualLength: value.length },
		});
	}

	// Convert bytes to hex string and parse as bigint
	const hex = u256ToHex(value);
	return BigInt(hex);
}

// Re-export for convenience
export default {
	u256FromHex,
	u256ToHex,
	u256FromBigInt,
	u256ToBigInt,
};
