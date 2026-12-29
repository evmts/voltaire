import { Eip712EncodingError } from "./errors.js";

const textEncoder = new TextEncoder();
const DOCS_PATH = "/crypto/eip712/encode-value#error-handling";

/**
 * @param {string} message
 * @param {Record<string, unknown>} context
 * @returns {never}
 */
function encodingError(message, context) {
	throw new Eip712EncodingError(message, {
		code: -32602,
		context,
		docsPath: DOCS_PATH,
	});
}

/**
 * Parse a bigint, safe integer number, or integer string.
 * @param {string} type
 * @param {unknown} value
 * @returns {bigint}
 */
function parseBigIntInput(type, value) {
	if (typeof value === "bigint") return value;
	if (typeof value === "number") {
		if (!Number.isInteger(value)) {
			encodingError(`Expected integer value for ${type}`, { type, value });
		}
		return BigInt(value);
	}
	if (typeof value === "string") {
		if (value.trim() === "") {
			encodingError(`Cannot encode empty string as ${type}`, { type, value });
		}
		try {
			return BigInt(value);
		} catch {
			encodingError(`Invalid integer string for ${type}`, { type, value });
		}
	}
	encodingError(`Cannot encode value of type ${typeof value} as ${type}`, {
		type,
		valueType: typeof value,
		value,
	});
}

/**
 * Encode 256-bit unsigned integer to big-endian 32-byte array.
 * @param {bigint} value
 * @returns {Uint8Array}
 */
function encodeWord256(value) {
	const result = new Uint8Array(32);
	let v = value;
	for (let i = 31; i >= 0; i--) {
		result[i] = Number(v & 0xffn);
		v >>= 8n;
	}
	return result;
}

/**
 * Parse and validate an integer value for uintN/intN and encode as 32-byte big-endian two's complement.
 * @param {string} type
 * @param {unknown} value
 * @param {boolean} isUnsigned
 * @param {number} bits
 * @returns {Uint8Array}
 */
function encodeInteger(type, value, isUnsigned, bits) {
	if (bits < 8 || bits > 256 || bits % 8 !== 0) {
		encodingError(`Invalid ${isUnsigned ? "uint" : "int"} size: ${bits}`, {
			type,
			bits,
		});
	}
	let num = parseBigIntInput(type, value);
	const shift = BigInt(bits);
	const min = isUnsigned ? 0n : -(1n << (shift - 1n));
	const max = isUnsigned ? (1n << shift) - 1n : (1n << (shift - 1n)) - 1n;
	if (num < min || num > max) {
		encodingError(`Value ${num} out of range for ${type} (${min} to ${max})`, {
			type,
			value: num,
			min,
			max,
		});
	}
	if (!isUnsigned && num < 0n) num = (1n << 256n) + num;
	return encodeWord256(num);
}

/**
 * Encode fixed-size bytesN (1 <= N <= 32), left-aligned in 32 bytes.
 * @param {string} type
 * @param {unknown} value
 * @param {number} size
 * @returns {Uint8Array}
 */
function encodeFixedBytes(type, value, size) {
	if (size < 1 || size > 32) {
		encodingError(`Invalid bytes size: ${type}`, { type, size });
	}
	if (!(value instanceof Uint8Array)) {
		encodingError(`${type} must be a Uint8Array`, {
			type,
			valueType: typeof value,
		});
	}
	if (value.length !== size) {
		encodingError(`${type} must be ${size} bytes, got ${value.length}`, {
			type,
			length: value.length,
			expected: size,
		});
	}
	const result = new Uint8Array(32);
	result.set(value, 0);
	return result;
}

/**
 * @param {unknown} value
 * @returns {Uint8Array}
 */
function encodeAddress(value) {
	if (!(value instanceof Uint8Array) || value.length !== 20) {
		encodingError("address must be a 20-byte Uint8Array", {
			type: "address",
			length: value instanceof Uint8Array ? value.length : undefined,
		});
	}
	const result = new Uint8Array(32);
	result.set(value, 12);
	return result;
}

/**
 * @param {unknown} value
 * @returns {Uint8Array}
 */
function encodeBool(value) {
	if (typeof value !== "boolean") {
		encodingError(`Expected boolean for bool, got ${typeof value}`, {
			type: "bool",
			valueType: typeof value,
		});
	}
	const result = new Uint8Array(32);
	result[31] = value ? 1 : 0;
	return result;
}

/**
 * Encode atomic (non-array, non-struct) EIP-712 value.
 * @param {string} type
 * @param {unknown} value
 * @param {(data: Uint8Array) => Uint8Array} keccak256
 * @returns {Uint8Array | null}
 */
function encodeAtomic(type, value, keccak256) {
	const intMatch = type.match(/^(u?)int(\d*)$/);
	if (intMatch) {
		const bits = intMatch[2] ? Number.parseInt(intMatch[2], 10) : 256;
		return encodeInteger(type, value, intMatch[1] === "u", bits);
	}
	if (type === "address") return encodeAddress(value);
	if (type === "bool") return encodeBool(value);
	if (type === "string") {
		if (typeof value !== "string") {
			encodingError(`Expected string for string, got ${typeof value}`, {
				type,
				valueType: typeof value,
			});
		}
		return keccak256(textEncoder.encode(value));
	}
	if (type === "bytes") {
		if (!(value instanceof Uint8Array)) {
			encodingError("bytes must be a Uint8Array", {
				type,
				valueType: typeof value,
			});
		}
		return keccak256(value);
	}
	const bytesMatch = type.match(/^bytes(\d+)$/);
	if (bytesMatch?.[1]) {
		return encodeFixedBytes(type, value, Number.parseInt(bytesMatch[1], 10));
	}
	return null;
}

/**
 * Encode fixed or dynamic EIP-712 array value.
 * @param {string} type
 * @param {string} baseType
 * @param {string | undefined} fixedLenStr
 * @param {unknown} value
 * @param {(t: string, v: any, types: any) => Uint8Array} encodeItem
 * @param {(data: Uint8Array) => Uint8Array} keccak256
 * @param {any} types
 * @returns {Uint8Array}
 */
function encodeArray(
	type,
	baseType,
	fixedLenStr,
	value,
	encodeItem,
	keccak256,
	types,
) {
	if (!Array.isArray(value)) {
		encodingError(`Expected array for type ${type}`, {
			type,
			valueType: typeof value,
		});
	}
	if (fixedLenStr) {
		const expectedLen = Number.parseInt(fixedLenStr, 10);
		if (value.length !== expectedLen) {
			encodingError(
				`Expected ${expectedLen} elements for ${type}, got ${value.length}`,
				{ type, expected: expectedLen, actual: value.length },
			);
		}
	}
	const concatenated = new Uint8Array(value.length * 32);
	for (let i = 0; i < value.length; i++) {
		concatenated.set(encodeItem(baseType, value[i], types), i * 32);
	}
	return keccak256(concatenated);
}

/**
 * Factory: Encode single value to 32 bytes according to EIP-712.
 *
 * Handles primitive types, arrays, strings, bytes, and custom structs.
 * Addresses must be pre-validated BrandedAddress types.
 *
 * @see https://voltaire.tevm.sh/crypto for crypto documentation
 * @since 0.0.0
 * @param {Object} deps - Crypto dependencies
 * @param {(data: Uint8Array) => Uint8Array} deps.keccak256 - Keccak256 hash function
 * @param {(type: string, data: import('./EIP712Type.js').Message, types: import('./EIP712Type.js').TypeDefinitions) => import('../../primitives/Hash/index.js').HashType} deps.hashStruct - Hash struct function
 * @returns {(type: string, value: import('./EIP712Type.js').MessageValue, types: import('./EIP712Type.js').TypeDefinitions) => Uint8Array} Function that encodes value
 * @throws {Eip712EncodingError} If type is unsupported or value format is invalid
 * @throws {Eip712InvalidMessageError} If a struct value is missing a required field (thrown by deps.hashStruct)
 * @example
 * ```javascript
 * import { EncodeValue, hashStruct } from './crypto/EIP712/index.js';
 * import { hash as keccak256 } from './crypto/Keccak256/hash.js';
 * const encodeValue = EncodeValue({ keccak256, hashStruct });
 * const encoded = encodeValue('uint256', 1n, {});
 * console.log(encoded.length); // 32
 * ```
 */
export function EncodeValue({ keccak256, hashStruct }) {
	return function encodeValue(type, value, types) {
		const arrayMatch = type.match(/^(.+)\[(\d*)\]$/);
		if (arrayMatch) {
			return encodeArray(
				type,
				/** @type {string} */ (arrayMatch[1]),
				arrayMatch[2],
				value,
				encodeValue,
				keccak256,
				types,
			);
		}

		if (types[type]) {
			const obj = /** @type {import('./EIP712Type.js').Message} */ (value);
			return hashStruct(type, obj, types);
		}

		const atomic = encodeAtomic(type, value, keccak256);
		if (atomic !== null) return atomic;

		encodingError(`Unsupported type: ${type}`, {
			type,
			availableTypes: Object.keys(types),
		});
	};
}
