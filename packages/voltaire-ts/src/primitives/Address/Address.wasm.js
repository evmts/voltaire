/**
 * WASM implementation of Ethereum Address type
 * Uses WebAssembly bindings to Zig implementation
 */

export * from "./constants.js";
export * from "./errors.js";

import * as Checksummed from "./ChecksumAddress.js";

export { Checksummed };

import * as Lowercase from "./LowercaseAddress.js";

export { Lowercase };

import * as Uppercase from "./UppercaseAddress.js";

export { Uppercase };

import * as loader from "../../wasm-loader/loader.js";
import { HEX_SIZE, SIZE } from "./constants.js";
import {
	InvalidAddressLengthError,
	InvalidHexFormatError,
	InvalidHexStringError,
	InvalidValueError,
} from "./errors.js";
import {
	setFromBase64Polyfill,
	setFromHexPolyfill,
	toBase64Polyfill,
} from "./polyfills.js";

/**
 * @typedef {import('./AddressType.js').AddressType} BrandedAddress
 */

// ============================================================================
// Factory Functions
// ============================================================================

/**
 * Universal factory for Address - accepts multiple input types
 * (Namespace API - use Address() for Class API)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {number | bigint | string | Uint8Array} value - Value to convert
 * @returns {BrandedAddress} Address bytes
 * @throws {InvalidValueError} If value type is unsupported
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const addr1 = Address.from("0x742d35Cc...");
 * const addr2 = Address.from(new Uint8Array(20));
 * const addr3 = Address.from(123n);
 * ```
 */
export function from(value) {
	if (typeof value === "string") {
		return fromHex(value);
	}
	if (value instanceof Uint8Array) {
		return fromBytes(value);
	}
	if (typeof value === "number" || typeof value === "bigint") {
		return fromNumber(value);
	}
	throw new InvalidValueError("Unsupported address value type", {
		value,
		expected: "string, number, bigint, or Uint8Array",
	});
}

/**
 * Parse hex string to Address (WASM accelerated)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {string} hex - Hex string with 0x prefix
 * @returns {BrandedAddress} Address bytes
 * @throws {InvalidHexStringError} If hex has the wrong length or contains invalid characters
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const addr = Address.fromHex("0x742d35Cc6634C0532925a3b844Bc9e7595f251e3");
 * ```
 */
export function fromHex(hex) {
	try {
		const bytes = loader.addressFromHex(hex);
		return /** @type {BrandedAddress} */ (bytes);
	} catch (e) {
		const err = e instanceof Error ? e : undefined;
		if (err?.message.includes("Invalid hex")) {
			throw new InvalidHexStringError("Invalid hex string", {
				value: hex,
				cause: err,
			});
		}
		if (err?.message.includes("Invalid length")) {
			throw new InvalidHexFormatError("Invalid hex format for address", {
				value: hex,
				cause: err,
			});
		}
		throw e;
	}
}

/**
 * Create Address from 20-byte buffer
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {Uint8Array} bytes - 20-byte buffer
 * @returns {BrandedAddress} Address bytes
 * @throws {InvalidAddressLengthError} If not exactly 20 bytes
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const bytes = new Uint8Array(20);
 * const addr = Address.fromBytes(bytes);
 * ```
 */
export function fromBytes(bytes) {
	if (bytes.length !== SIZE) {
		throw new InvalidAddressLengthError("Invalid address length", {
			value: bytes,
			context: { actualLength: bytes.length },
		});
	}
	return /** @type {BrandedAddress} */ (new Uint8Array(bytes));
}

/**
 * Create Address from number or bigint (right-padded to 20 bytes)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {number | bigint} value - Numeric value
 * @returns {BrandedAddress} Address bytes
 * @throws {RangeError} If value is a number that is not an integer
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const addr = Address.fromNumber(123n);
 * ```
 */
export function fromNumber(value) {
	const n = typeof value === "bigint" ? value : BigInt(value);
	const bytes = new Uint8Array(SIZE);
	let temp = n;
	for (let i = SIZE - 1; i >= 0; i--) {
		bytes[i] = Number(temp & 0xffn);
		temp >>= 8n;
	}
	return /** @type {BrandedAddress} */ (bytes);
}

/**
 * Derive Address from secp256k1 public key coordinates (keccak256(pubkey)[12:32])
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {bigint | Uint8Array} xOrPublicKey - X coordinate or 64-byte uncompressed public key (without 0x04 prefix)
 * @param {bigint} [y] - Y coordinate (required when first argument is bigint)
 * @returns {BrandedAddress} Address bytes
 * @throws {InvalidAddressLengthError} If Uint8Array public key is not 64 bytes
 * @throws {InvalidValueError} If x is bigint without bigint y
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const addr = Address.fromPublicKey(xCoord, yCoord);
 * ```
 */
export function fromPublicKey(xOrPublicKey, y) {
	/** @type {Uint8Array} */
	let pubkey;
	if (xOrPublicKey instanceof Uint8Array) {
		if (xOrPublicKey.length !== 64) {
			throw new InvalidAddressLengthError(
				`Invalid public key length: expected 64 bytes, got ${xOrPublicKey.length}`,
				{
					value: xOrPublicKey.length,
					expected: "64 bytes",
				},
			);
		}
		pubkey = xOrPublicKey;
	} else {
		if (typeof y !== "bigint") {
			throw new InvalidValueError(
				"When x is bigint, y coordinate must also be provided as bigint",
				{
					value: typeof y,
					expected: "bigint",
				},
			);
		}
		// Encode public key as 64 bytes (x || y, no 0x04 prefix per Yellow Paper)
		pubkey = new Uint8Array(64);

		// Write x coordinate (32 bytes, big-endian)
		let tempX = xOrPublicKey;
		for (let i = 31; i >= 0; i--) {
			pubkey[i] = Number(tempX & 0xffn);
			tempX >>= 8n;
		}

		// Write y coordinate (32 bytes, big-endian)
		let tempY = y;
		for (let i = 63; i >= 32; i--) {
			pubkey[i] = Number(tempY & 0xffn);
			tempY >>= 8n;
		}
	}

	// Hash and take last 20 bytes
	const hash = loader.keccak256(pubkey);
	return /** @type {BrandedAddress} */ (hash.slice(12));
}

/**
 * Decode Address from ABI-encoded bytes (left-padded to 32 bytes)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {Uint8Array} value - ABI-encoded address (32 bytes)
 * @returns {BrandedAddress} Address bytes
 * @throws {InvalidAddressLengthError} If not 32 bytes
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const abiEncoded = new Uint8Array(32); // 12 zero bytes + 20 address bytes
 * const addr = Address.fromAbiEncoded(abiEncoded);
 * ```
 */
export function fromAbiEncoded(value) {
	if (value.length !== 32) {
		throw new InvalidAddressLengthError("Invalid ABI-encoded address length", {
			value,
			expected: "32 bytes",
			context: { actualLength: value.length },
		});
	}
	return /** @type {BrandedAddress} */ (value.slice(12));
}

// ============================================================================
// Conversion Functions
// ============================================================================

/**
 * Convert Address to lowercase hex string (WASM accelerated)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} address - Address to convert
 * @returns {import('../Hex/index.js').HexType} Lowercase hex string with 0x prefix
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If address is not 20 bytes
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const hex = Address.toHex(addr);
 * // "0x742d35cc6634c0532925a3b844bc9e7595f251e3"
 * ```
 */
export function toHex(address) {
	return /** @type {import('../Hex/index.js').HexType} */ (
		loader.addressToHex(address)
	);
}

/**
 * Convert Address to EIP-55 checksummed hex string (WASM accelerated)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} address - Address to convert
 * @returns {import('./ChecksumAddress.js').Checksummed} Checksummed hex string
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If address is not 20 bytes
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const checksummed = Address.toChecksummed(addr);
 * // "0x742d35Cc6634c0532925a3b844bc9e7595F251E3"
 * ```
 */
export function toChecksummed(address) {
	return /** @type {import('./ChecksumAddress.js').Checksummed} */ (
		loader.addressToChecksumHex(address)
	);
}

/**
 * Convert Address to lowercase hex string
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} address - Address to convert
 * @returns {import('./LowercaseAddress.js').Lowercase} Lowercase hex string
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If address is not 20 bytes
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const lower = Address.toLowercase(addr);
 * ```
 */
export function toLowercase(address) {
	return /** @type {import('./LowercaseAddress.js').Lowercase} */ (
		loader.addressToHex(address)
	);
}

/**
 * Convert Address to uppercase hex string
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} address - Address to convert
 * @returns {import('./UppercaseAddress.js').Uppercase} Uppercase hex string
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If address is not 20 bytes
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const upper = Address.toUppercase(addr);
 * ```
 */
export function toUppercase(address) {
	return /** @type {import('./UppercaseAddress.js').Uppercase} */ (
		loader.addressToHex(address).toUpperCase()
	);
}

/**
 * Convert Address to Uint256 representation (left-padded to 32 bytes)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} address - Address to convert
 * @returns {import('../Uint/Uint256Type.js').Uint256Type} Branded unsigned integer
 * @throws {TypeError} If address is shorter than 20 bytes
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const u256 = Address.toU256(addr);
 * ```
 */
export function toU256(address) {
	// Convert 20-byte address to bigint (unsigned 160-bit)
	let value = 0n;
	for (let i = 0; i < SIZE; i++) {
		value = (value << 8n) + BigInt(/** @type {number} */ (address[i]));
	}
	return /** @type {import('../Uint/Uint256Type.js').Uint256Type} */ (value);
}

/**
 * Encode Address for ABI (left-padded to 32 bytes)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} address - Address to encode
 * @returns {Uint8Array} ABI-encoded address (32 bytes)
 * @throws {RangeError} If address is longer than 20 bytes
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const encoded = Address.toAbiEncoded(addr);
 * ```
 */
export function toAbiEncoded(address) {
	const bytes = new Uint8Array(32);
	bytes.set(address, 12); // Left-pad with 12 zero bytes
	return bytes;
}

/**
 * Convert Address to abbreviated hex string (0x1234...5678)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} address - Address to format
 * @returns {string} Abbreviated hex string
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If address is not 20 bytes
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const short = Address.toShortHex(addr);
 * // "0x742d...51e3"
 * ```
 */
export function toShortHex(address, sliceLength = 4, endLength = sliceLength) {
	const hex = loader.addressToHex(address);
	// Remove 0x for slicing math, then re-add
	const body = hex.slice(2);
	const totalLen = body.length; // 40
	const startChars = Math.max(0, Math.min(totalLen, sliceLength));
	const endChars = Math.max(0, Math.min(totalLen - startChars, endLength));
	if (startChars + endChars >= totalLen) return hex;
	return `0x${body.slice(0, startChars)}...${body.slice(-endChars)}`;
}

/**
 * Format Address as an EIP-55 checksummed hex string
 *
 * Mirrors the behavior of format() in the TS implementation and is
 * equivalent to toChecksummed(address).
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {BrandedAddress} address - Address to format
 * @returns {import('./ChecksumAddress.js').Checksummed} Checksummed hex string
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If address is not 20 bytes or the WASM call fails
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const addr = Address.fromHex("0x5aaeb6053f3e94c9b9a09f33669435e7ef1beaed");
 * const formatted = Address.format(addr);
 * // "0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed"
 * ```
 */
export function format(address) {
	return toChecksummed(address);
}

// ============================================================================
// Validation & Comparison Functions
// ============================================================================

/**
 * Check if Address is zero address (0x0000...0000) (WASM accelerated)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} address - Address to check
 * @returns {boolean} True if zero address
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If address is not 20 bytes
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * if (Address.isZero(addr)) { ... }
 * ```
 */
export function isZero(address) {
	return loader.addressIsZero(address);
}

/**
 * Compare two addresses for equality (WASM accelerated)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} a - First address
 * @param {BrandedAddress} b - Second address
 * @returns {boolean} True if equal
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If a or b is not 20 bytes
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * if (Address.equals(addr1, addr2)) { ... }
 * ```
 */
export function equals(a, b) {
	return loader.addressEquals(a, b);
}

/**
 * Validate hex string format (40 hex chars, optional 0x prefix)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {string} hex - Hex string to validate
 * @returns {boolean} True if valid format
 * @throws {never} Never throws
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * if (Address.isValid("0x742d35...")) { ... }
 * ```
 */
export function isValid(hex) {
	if (hex.startsWith("0x")) {
		return hex.length === HEX_SIZE && /^0x[0-9a-fA-F]{40}$/.test(hex);
	}
	return hex.length === 40 && /^[0-9a-fA-F]{40}$/.test(hex);
}

/**
 * Validate EIP-55 checksum (WASM accelerated)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {string} hex - Hex string to validate
 * @returns {boolean} True if checksum is valid
 * @throws {never} Never throws - returns false on errors
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * if (Address.isValidChecksum("0x742d35Cc...")) { ... }
 * ```
 */
export function isValidChecksum(hex) {
	try {
		return loader.addressValidateChecksum(hex);
	} catch {
		return false;
	}
}

/**
 * Type guard for Address
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {unknown} value - Value to check
 * @returns {value is BrandedAddress} True if valid Address
 * @throws {never} Never throws
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * if (Address.is(value)) { ... }
 * ```
 */
export function is(value) {
	return value instanceof Uint8Array && value.length === SIZE;
}

/**
 * Lexicographic comparison of two addresses
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} a - First address
 * @param {BrandedAddress} b - Second address
 * @returns {-1 | 0 | 1} -1 if a < b, 0 if equal, 1 if a > b
 * @throws {never} Never throws
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const result = Address.compare(addr1, addr2);
 * ```
 */
export function compare(a, b) {
	for (let i = 0; i < SIZE; i++) {
		const ai = /** @type {number} */ (a[i]);
		const bi = /** @type {number} */ (b[i]);
		if (ai < bi) return -1;
		if (ai > bi) return 1;
	}
	return 0;
}

/**
 * Check if first address is less than second
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} a - First address
 * @param {BrandedAddress} b - Second address
 * @returns {boolean} True if a < b
 * @throws {never} Never throws
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * if (Address.lessThan(addr1, addr2)) { ... }
 * ```
 */
export function lessThan(a, b) {
	return compare(a, b) === -1;
}

/**
 * Check if first address is greater than second
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} a - First address
 * @param {BrandedAddress} b - Second address
 * @returns {boolean} True if a > b
 * @throws {never} Never throws
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * if (Address.greaterThan(addr1, addr2)) { ... }
 * ```
 */
export function greaterThan(a, b) {
	return compare(a, b) === 1;
}

// ============================================================================
// Contract Address Calculation
// ============================================================================

/**
 * Calculate CREATE contract address (WASM accelerated)
 * Formula: keccak256(rlp([sender, nonce]))[12:32]
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} sender - Deployer address
 * @param {number} nonce - Account nonce
 * @returns {BrandedAddress} Computed contract address
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If sender is not 20 bytes or the WASM call fails
 * @throws {RangeError} If nonce is a number that is not an integer
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const contractAddr = Address.calculateCreateAddress(sender, 42);
 * ```
 */
export function calculateCreateAddress(sender, nonce) {
	const bytes = loader.calculateCreateAddress(sender, nonce);
	return /** @type {BrandedAddress} */ (bytes);
}

/**
 * Calculate CREATE2 contract address (WASM accelerated)
 * Formula: keccak256(0xff ++ sender ++ salt ++ keccak256(initCode))[12:32]
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {BrandedAddress} sender - Deployer address
 * @param {Uint8Array} salt - 32-byte salt
 * @param {Uint8Array} initCode - Contract initialization code
 * @returns {BrandedAddress} Computed contract address
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If sender is not 20 bytes, salt is not 32 bytes, or the WASM call fails
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const salt = new Uint8Array(32);
 * const initCode = new Uint8Array([0x60, 0x80, ...]);
 * const contractAddr = Address.calculateCreate2Address(sender, salt, initCode);
 * ```
 */
export function calculateCreate2Address(sender, salt, initCode) {
	const bytes = loader.calculateCreate2Address(sender, salt, initCode);
	return /** @type {BrandedAddress} */ (bytes);
}

// ============================================================================
// Constants
// ============================================================================

/**
 * Zero address constant
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @returns {BrandedAddress} Zero address (0x0000...0000)
 * @throws {never} Never throws
 * @example
 * ```javascript
 * import * as Address from './primitives/Address/Address.wasm.js';
 * const zeroAddr = Address.zero();
 * ```
 */
export function zero() {
	return /** @type {BrandedAddress} */ (new Uint8Array(SIZE));
}

// ============================================================================
// Constructor Function
// ============================================================================

/**
 * Creates Address instances (WASM implementation)
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @since 0.0.0
 * @param {number | bigint | string | Uint8Array} value - Value to convert
 * @returns {BrandedAddress} Address instance
 * @throws {Error} If value format is invalid
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @example
 * ```javascript
 * import { Address } from './primitives/Address/Address.wasm.js';
 * const addr = Address('0x742d35Cc6634C0532925a3b844Bc9e7595f251e3');
 * ```
 */
export function Address(value) {
	return from(value);
}

// Alias for Address()
/** @param {number | bigint | string | Uint8Array} value */
Address.from = (value) => from(value);

/** @param {string} value */
Address.fromBase64 = (value) => Uint8Array.fromBase64(value);

/** @param {string} value */
Address.fromHex = (value) => fromHex(value);

/** @param {Uint8Array} value */
Address.fromBytes = (value) => fromBytes(value);

/** @param {number | bigint} value */
Address.fromNumber = (value) => fromNumber(value);

/**
 * @param {bigint | Uint8Array} x
 * @param {bigint} [y]
 */
Address.fromPublicKey = (x, y) => fromPublicKey(x, y);

/** @param {Uint8Array} value */
Address.fromAbiEncoded = (value) => fromAbiEncoded(value);

// Static utility methods
Address.toHex = toHex;
Address.toChecksummed = toChecksummed;
Address.toLowercase = toLowercase;
Address.toUppercase = toUppercase;
Address.toU256 = toU256;
Address.toAbiEncoded = toAbiEncoded;
Address.toShortHex = toShortHex;
Address.isZero = isZero;
Address.equals = equals;
Address.isValid = isValid;
Address.isValidChecksum = isValidChecksum;
Address.is = is;
Address.zero = zero;
Address.compare = compare;
Address.lessThan = lessThan;
Address.greaterThan = greaterThan;
Address.calculateCreateAddress = calculateCreateAddress;
Address.calculateCreate2Address = calculateCreate2Address;
Address.SIZE = SIZE;

// Prototype methods
Address.prototype.toBase64 = Uint8Array.prototype.toBase64 ?? toBase64Polyfill;
Address.prototype.setFromBase64 =
	Uint8Array.prototype.setFromBase64 ?? setFromBase64Polyfill;
Address.prototype.toHex = Function.prototype.call.bind(toHex);
Address.prototype.setFromHex =
	Uint8Array.prototype.setFromHex ?? setFromHexPolyfill;
Address.prototype.toChecksummed = Function.prototype.call.bind(toChecksummed);
Address.prototype.toLowercase = Function.prototype.call.bind(toLowercase);
Address.prototype.toUppercase = Function.prototype.call.bind(toUppercase);
Address.prototype.toU256 = Function.prototype.call.bind(toU256);
Address.prototype.toAbiEncoded = Function.prototype.call.bind(toAbiEncoded);
Address.prototype.toShortHex = Function.prototype.call.bind(toShortHex);
Address.prototype.format = Function.prototype.call.bind(format);
Address.prototype.compare = Function.prototype.call.bind(compare);
Address.prototype.lessThan = Function.prototype.call.bind(lessThan);
Address.prototype.greaterThan = Function.prototype.call.bind(greaterThan);
Address.prototype.isZero = Function.prototype.call.bind(isZero);
Address.prototype.equals = Function.prototype.call.bind(equals);
Address.prototype.calculateCreateAddress = Function.prototype.call.bind(
	calculateCreateAddress,
);
Address.prototype.calculateCreate2Address = Function.prototype.call.bind(
	calculateCreate2Address,
);
