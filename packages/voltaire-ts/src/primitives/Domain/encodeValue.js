import * as BrandedAddress from "../Address/internal-index.js";
import * as Hex from "../Hex/index.js";
import { encodeType } from "./encodeType.js";
import { InvalidDomainTypeError, InvalidEIP712ValueError } from "./errors.js";

const textEncoder = new TextEncoder();
const ARRAY_TYPE_REGEX = /^(.+)\[(\d*)\]$/;
const BYTES_N_REGEX = /^bytes(\d+)$/;
const UINT_N_REGEX = /^uint(\d+)$/;

/**
 * @typedef {{ readonly name: string; readonly type: string }} EIP712Field
 * @typedef {Record<string, readonly EIP712Field[]>} EIP712Types
 */

/**
 * Concatenate encoded 32-byte chunks with an optional leading prefix.
 * @param {Uint8Array | null} prefix
 * @param {readonly Uint8Array[]} chunks
 * @returns {Uint8Array}
 */
function concatChunks(prefix, chunks) {
	let totalLength = prefix ? prefix.length : 0;
	for (const chunk of chunks) {
		totalLength += chunk.length;
	}
	const out = new Uint8Array(totalLength);
	let offset = 0;
	if (prefix) {
		out.set(prefix, 0);
		offset = prefix.length;
	}
	for (const chunk of chunks) {
		out.set(chunk, offset);
		offset += chunk.length;
	}
	return out;
}

/**
 * Encode dynamic or fixed-size EIP-712 array value.
 * @param {string} type
 * @param {RegExpExecArray} arrayMatch
 * @param {any} value
 * @param {EIP712Types} types
 * @param {{ keccak256: (data: Uint8Array) => Uint8Array }} crypto
 * @returns {Uint8Array}
 */
function encodeArrayValue(type, arrayMatch, value, types, crypto) {
	const baseType = /** @type {string} */ (arrayMatch[1]);
	if (!Array.isArray(value)) {
		throw new InvalidEIP712ValueError(`Expected array for type ${type}`, {
			value,
			expected: "array",
			type,
		});
	}
	if (arrayMatch[2] && value.length !== Number(arrayMatch[2])) {
		throw new InvalidEIP712ValueError(
			`Invalid array length for ${type}: expected ${arrayMatch[2]}, got ${value.length}`,
			{ value, expected: `${arrayMatch[2]} elements`, type },
		);
	}
	const encodedElements = value.map((elem) =>
		encodeValue(baseType, elem, types, crypto),
	);
	return crypto.keccak256(concatChunks(null, encodedElements));
}

/**
 * Encode custom EIP-712 struct value.
 * @param {string} type
 * @param {any} value
 * @param {EIP712Types} types
 * @param {{ keccak256: (data: Uint8Array) => Uint8Array }} crypto
 * @returns {Uint8Array}
 */
function encodeStructValue(type, value, types, crypto) {
	const typeFields = /** @type {EIP712Field[]} */ (types[type]);
	if (!typeFields) {
		throw new InvalidDomainTypeError(type, { value: types });
	}
	const typeString = encodeType(type, types);
	const typeHash = crypto.keccak256(textEncoder.encode(typeString));
	const encodedFields = typeFields.map((field) =>
		encodeValue(field.type, value[field.name], types, crypto),
	);
	return crypto.keccak256(concatChunks(typeHash, encodedFields));
}

/**
 * Encode EIP-712 value according to type
 *
 * @param {string} type - Field type
 * @param {any} value - Field value
 * @param {EIP712Types} types - Type definitions
 * @param {object} crypto - Crypto dependencies
 * @param {(data: Uint8Array) => Uint8Array} crypto.keccak256 - Keccak256 hash function
 * @returns {Uint8Array} Encoded value (32 bytes)
 * @throws {InvalidEIP712ValueError} If value encoding fails
 * @throws {InvalidDomainTypeError} If type is not found
 */
export function encodeValue(type, value, types, crypto) {
	// Handle string/bytes specially (need to hash)
	if (type === "string" || type === "bytes") {
		return encodeStringOrBytes(type, value, crypto);
	}

	// Handle array types - both dynamic (uint256[]) and fixed-size (uint256[3])
	const arrayMatch = ARRAY_TYPE_REGEX.exec(type);
	if (arrayMatch) {
		return encodeArrayValue(type, arrayMatch, value, types, crypto);
	}

	// Handle custom struct types (Object.hasOwn prevents prototype pollution)
	if (Object.hasOwn(types, type)) {
		return encodeStructValue(type, value, types, crypto);
	}

	// Handle atomic types
	return encodeAtomicValue(type, value);
}

/**
 * Encode atomic EIP-712 value
 *
 * @param {string} type - Field type
 * @param {any} value - Field value
 * @returns {Uint8Array} Encoded value (32 bytes)
 * @throws {InvalidEIP712ValueError} If type is invalid or unknown
 */
// biome-ignore lint/complexity/noExcessiveCognitiveComplexity: EIP-712 atomic type encoding requires handling many primitive types
function encodeAtomicValue(type, value) {
	const result = new Uint8Array(32);

	// Address: left-pad to 32 bytes
	if (type === "address") {
		const addr = typeof value === "string" ? BrandedAddress.from(value) : value;
		result.set(addr, 12); // Left-pad with 12 zeros
		return result;
	}

	// Bool: 0x00...00 or 0x00...01
	if (type === "bool") {
		result[31] = value ? 1 : 0;
		return result;
	}

	// Bytes1-32: right-pad to 32 bytes
	const bytesMatch = BYTES_N_REGEX.exec(type);
	if (bytesMatch) {
		const size = Number.parseInt(/** @type {string} */ (bytesMatch[1]), 10);
		if (size < 1 || size > 32) {
			throw new InvalidEIP712ValueError(`Invalid bytes size: ${size}`, {
				value: size,
				expected: "1-32",
				type,
			});
		}
		const bytes = value instanceof Uint8Array ? value : Hex.toBytes(value);
		if (bytes.length > size) {
			throw new InvalidEIP712ValueError(
				`Value exceeds ${type} length: got ${bytes.length} bytes`,
				{ value: bytes.length, expected: `<= ${size} bytes`, type },
			);
		}
		result.set(bytes, 0);
		return result;
	}

	// Uint8-256: left-pad to 32 bytes
	const uintMatch = UINT_N_REGEX.exec(type);
	if (uintMatch) {
		const bits = Number.parseInt(/** @type {string} */ (uintMatch[1]), 10);
		if (bits < 8 || bits > 256 || bits % 8 !== 0) {
			throw new InvalidEIP712ValueError(`Invalid uint size: ${bits}`, {
				value: bits,
				expected: "8-256, multiple of 8",
				type,
			});
		}
		const num = typeof value === "bigint" ? value : BigInt(value);
		// Validate range
		const max = (1n << BigInt(bits)) - 1n;
		if (num < 0n || num > max) {
			throw new InvalidEIP712ValueError(
				`Value ${num} out of range for ${type} (0 to ${max})`,
				{
					value: num,
					expected: `0 to ${max}`,
					type,
				},
			);
		}
		// Write bigint to bytes (big-endian)
		for (let i = 31; i >= 0; i--) {
			result[i] = Number(num >> BigInt((31 - i) * 8)) & 0xff;
		}
		return result;
	}

	// Int8-256: left-pad to 32 bytes (two's complement)
	const intMatch = type.match(/^int(\d+)$/);
	if (intMatch) {
		const bits = Number.parseInt(/** @type {string} */ (intMatch[1]), 10);
		if (bits < 8 || bits > 256 || bits % 8 !== 0) {
			throw new InvalidEIP712ValueError(`Invalid int size: ${bits}`, {
				value: bits,
				expected: "8-256, multiple of 8",
				type,
			});
		}
		let num = typeof value === "bigint" ? value : BigInt(value);
		// Validate range
		const min = -(1n << (BigInt(bits) - 1n));
		const max = (1n << (BigInt(bits) - 1n)) - 1n;
		if (num < min || num > max) {
			throw new InvalidEIP712ValueError(
				`Value ${num} out of range for ${type} (${min} to ${max})`,
				{
					value: num,
					expected: `${min} to ${max}`,
					type,
				},
			);
		}
		// Handle negative numbers (two's complement)
		if (num < 0n) {
			num = (1n << 256n) + num;
		}
		// Write bigint to bytes (big-endian)
		for (let i = 31; i >= 0; i--) {
			result[i] = Number(num >> BigInt((31 - i) * 8)) & 0xff;
		}
		return result;
	}

	throw new InvalidEIP712ValueError(`Unknown type: ${type}`, {
		value: type,
		expected: "address, bool, bytes, bytesN, uintN, intN, or custom type",
		type,
	});
}

/**
 * Encode string or dynamic bytes value
 *
 * @param {string} type - Field type (string or bytes)
 * @param {any} value - Field value
 * @param {object} crypto - Crypto dependencies
 * @param {(data: Uint8Array) => Uint8Array} crypto.keccak256 - Keccak256 hash function
 * @returns {Uint8Array} Encoded value (32 bytes)
 * @throws {InvalidEIP712ValueError} If type is not string or bytes
 */
export function encodeStringOrBytes(type, value, crypto) {
	if (type === "string") {
		return crypto.keccak256(textEncoder.encode(value));
	}
	if (type === "bytes") {
		const bytes = value instanceof Uint8Array ? value : Hex.toBytes(value);
		return crypto.keccak256(bytes);
	}
	throw new InvalidEIP712ValueError(`Not a string or bytes type: ${type}`, {
		value: type,
		expected: "string or bytes",
		type,
	});
}
