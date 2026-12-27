import { Address } from "../Address/index.js";
import * as Hex from "../Hex/index.js";
import { AbiEncodingError, AbiParameterMismatchError } from "./Errors.js";

const textEncoder = new TextEncoder();
const FIXED_ARRAY_REGEX = /^(.+)\[(\d+)\]$/;
const UINT_TYPE_REGEX = /^uint(\d+)?$/;
const INT_TYPE_REGEX = /^int(\d+)?$/;
const BYTES_N_REGEX = /^bytes(\d+)$/;

/**
 * Parse and validate Solidity integer bit width (8..256, multiple of 8).
 * @param {string | undefined} raw
 * @param {string} type
 * @returns {number}
 */
function parseIntBits(raw, type) {
	const bits = raw === undefined ? 256 : Number(raw);
	if (bits < 8 || bits > 256 || bits % 8 !== 0) {
		throw new AbiEncodingError(`Invalid integer bit width in type: ${type}`, {
			context: { type, bits },
		});
	}
	return bits;
}

/**
 * ABI encodePacked - compact encoding without padding
 * Used for hash computations where standard ABI encoding would waste space
 *
 * @param {readonly string[]} types - Array of type strings
 * @param {readonly unknown[]} values - Array of values to encode
 * @returns {import("../Hex/index.js").HexType} Encoded data (hex string)
 * @throws {AbiParameterMismatchError} If types and values length mismatch
 * @throws {AbiEncodingError} If encoding fails or unsupported type
 *
 * @example
 * ```typescript
 * // Standard use case: creating signature hashes
 * const encoded = Abi.encodePacked(
 *   ["address", "uint256"],
 *   ["0x742d35cc6634c0532925a3b844bc9e7595f251e3", 100n]
 * );
 * // No padding - address is 20 bytes, uint256 is 32 bytes (but only uses needed bytes)
 * ```
 */
export function encodePacked(types, values) {
	if (types.length !== values.length) {
		throw new AbiParameterMismatchError(
			`Type/value count mismatch: ${types.length} types, ${values.length} values`,
			{
				value: values.length,
				expected: `${types.length} values`,
				context: { types, values },
			},
		);
	}

	const parts = [];

	for (let i = 0; i < types.length; i++) {
		const type = types[i];
		const value = values[i];

		if (!type) continue;

		parts.push(encodePackedValue(type, value));
	}

	// Concatenate all parts
	const totalLength = parts.reduce((sum, part) => sum + part.length, 0);
	const result = new Uint8Array(totalLength);
	let offset = 0;
	for (const part of parts) {
		result.set(part, offset);
		offset += part.length;
	}

	return Hex.fromBytes(result);
}

/**
 * Encode a single value in packed format
 *
 * @param {string} type - Solidity type
 * @param {unknown} value - Value to encode
 * @param {boolean} [isArrayElement=false] - Whether this is an array element (elements are padded)
 * @returns {Uint8Array} Encoded bytes (no padding for non-array top-level values)
 */
// biome-ignore lint/complexity/noExcessiveCognitiveComplexity: complex type handling is necessary
function encodePackedValue(type, value, isArrayElement = false) {
	// Arrays - check this FIRST before other type checks
	// because "uint256[]" starts with "uint" but should be handled as array
	// Per Solidity spec: array elements ARE padded to 32 bytes
	if (type.endsWith("[]")) {
		const elementType = type.slice(0, -2);
		const array = /** @type {unknown[]} */ (value);
		const parts = [];
		for (const item of array) {
			parts.push(encodePackedValue(elementType, item, true)); // Array elements are padded
		}
		const totalLength = parts.reduce((sum, part) => sum + part.length, 0);
		const result = new Uint8Array(totalLength);
		let offset = 0;
		for (const part of parts) {
			result.set(part, offset);
			offset += part.length;
		}
		return result;
	}

	// Fixed arrays - also check early
	const fixedArrayMatch = FIXED_ARRAY_REGEX.exec(type);
	if (fixedArrayMatch?.[1] && fixedArrayMatch[2]) {
		const elementType = fixedArrayMatch[1];
		const length = Number.parseInt(fixedArrayMatch[2], 10);
		const array = /** @type {unknown[]} */ (value);
		if (array.length !== length) {
			throw new AbiEncodingError(
				`Invalid ${type} length: expected ${length}, got ${array.length}`,
				{
					context: {
						type,
						expectedLength: length,
						actualLength: array.length,
						value: array,
					},
				},
			);
		}
		const parts = [];
		for (const item of array) {
			parts.push(encodePackedValue(elementType, item, true)); // Array elements are padded
		}
		const totalLength = parts.reduce((sum, part) => sum + part.length, 0);
		const result = new Uint8Array(totalLength);
		let offset = 0;
		for (const part of parts) {
			result.set(part, offset);
			offset += part.length;
		}
		return result;
	}

	// Address - 20 bytes normally, 32 bytes when array element
	if (type === "address") {
		const addr = typeof value === "string" ? Address.fromHex(value) : value;
		if (isArrayElement) {
			// Pad to 32 bytes (left-padded with zeros)
			const padded = new Uint8Array(32);
			padded.set(/** @type {Uint8Array} */ (addr), 12);
			return padded;
		}
		return /** @type {Uint8Array} */ (addr);
	}

	// Bool - 1 byte normally, 32 bytes when array element
	if (type === "bool") {
		if (isArrayElement) {
			const padded = new Uint8Array(32);
			padded[31] = value ? 1 : 0;
			return padded;
		}
		return new Uint8Array([value ? 1 : 0]);
	}

	// String - UTF-8 bytes, no length prefix
	if (type === "string") {
		return textEncoder.encode(/** @type {string} */ (value));
	}

	// Bytes - raw bytes, no length prefix
	if (type === "bytes") {
		if (typeof value === "string") {
			return Hex.toBytes(value);
		}
		return /** @type {Uint8Array} */ (value);
	}

	// Fixed bytes are right-padded only inside arrays.
	const bytesMatch = BYTES_N_REGEX.exec(type);
	if (bytesMatch?.[1]) {
		const size = Number(bytesMatch[1]);
		if (size >= 1 && size <= 32) {
			const bytes =
				typeof value === "string"
					? Hex.toBytes(value)
					: /** @type {Uint8Array} */ (value);
			if (bytes.length !== size) {
				throw new AbiEncodingError(
					`Invalid ${type} length: expected ${size}, got ${bytes.length}`,
					{
						context: { type, expectedSize: size, actualSize: bytes.length },
					},
				);
			}
			if (isArrayElement && size < 32) {
				const word = new Uint8Array(32);
				word.set(bytes);
				return word;
			}
			return bytes;
		}
	}

	// Uint - minimal bytes needed normally, 32 bytes when array element
	const uintMatch = UINT_TYPE_REGEX.exec(type);
	if (uintMatch) {
		const bits = parseIntBits(uintMatch[1], type);
		const bytes = isArrayElement ? 32 : bits / 8;
		let bigintValue;
		if (typeof value === "number") {
			bigintValue = BigInt(value);
		} else if (typeof value === "bigint") {
			bigintValue = value;
		} else {
			bigintValue = BigInt(
				/** @type {string | number | bigint | boolean} */ (value),
			);
		}

		const max = (1n << BigInt(bits)) - 1n;
		if (bigintValue < 0n || bigintValue > max) {
			throw new AbiEncodingError(
				`Value ${bigintValue} out of range for ${type}`,
				{ context: { type, value: bigintValue, bits } },
			);
		}

		// Convert to bytes (big-endian, right-aligned for padding)
		const result = new Uint8Array(bytes);
		let v = bigintValue;
		for (let i = bytes - 1; i >= 0; i--) {
			result[i] = Number(v & 0xffn);
			v >>= 8n;
		}
		return result;
	}

	// Int - minimal bytes needed normally, 32 bytes when array element (two's complement)
	const intMatch = INT_TYPE_REGEX.exec(type);
	if (intMatch) {
		const bits = parseIntBits(intMatch[1], type);
		const targetBytes = isArrayElement ? 32 : bits / 8;
		let bigintValue;
		if (typeof value === "number") {
			bigintValue = BigInt(value);
		} else if (typeof value === "bigint") {
			bigintValue = value;
		} else {
			bigintValue = BigInt(
				/** @type {string | number | bigint | boolean} */ (value),
			);
		}

		const min = -(1n << BigInt(bits - 1));
		const max = (1n << BigInt(bits - 1)) - 1n;
		if (bigintValue < min || bigintValue > max) {
			throw new AbiEncodingError(
				`Value ${bigintValue} out of range for ${type}`,
				{ context: { type, value: bigintValue, bits } },
			);
		}

		// Convert to two's complement if negative
		// For array elements, use 256 bits; otherwise use the type's bit size
		const signBits = isArrayElement ? 256 : bits;
		const unsigned =
			bigintValue < 0n ? (1n << BigInt(signBits)) + bigintValue : bigintValue;

		// Convert to bytes (big-endian)
		const result = new Uint8Array(targetBytes);
		let v = unsigned;
		for (let i = targetBytes - 1; i >= 0; i--) {
			result[i] = Number(v & 0xffn);
			v >>= 8n;
		}
		return result;
	}

	throw new AbiEncodingError(`Unsupported packed type: ${type}`, {
		context: { type, value },
	});
}
