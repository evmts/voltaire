import { Eip712EncodingError } from "./errors.js";

const textEncoder = new TextEncoder();
const DOCS_PATH = "/crypto/eip712/encode-value#error-handling";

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
		throw new Eip712EncodingError(
			`Invalid ${isUnsigned ? "uint" : "int"} size: ${bits}`,
			{ code: -32602, context: { type, bits }, docsPath: DOCS_PATH },
		);
	}

	/** @type {bigint} */
	let num;
	if (typeof value === "bigint") {
		num = value;
	} else if (typeof value === "number") {
		if (!Number.isInteger(value)) {
			throw new Eip712EncodingError(`Expected integer value for ${type}`, {
				code: -32602,
				context: { type, value },
				docsPath: DOCS_PATH,
			});
		}
		num = BigInt(value);
	} else if (typeof value === "string") {
		if (value.trim() === "") {
			throw new Eip712EncodingError(`Cannot encode empty string as ${type}`, {
				code: -32602,
				context: { type, value },
				docsPath: DOCS_PATH,
			});
		}
		try {
			num = BigInt(value);
		} catch {
			throw new Eip712EncodingError(`Invalid integer string for ${type}`, {
				code: -32602,
				context: { type, value },
				docsPath: DOCS_PATH,
			});
		}
	} else {
		throw new Eip712EncodingError(
			`Cannot encode value of type ${typeof value} as ${type}`,
			{
				code: -32602,
				context: { type, valueType: typeof value, value },
				docsPath: DOCS_PATH,
			},
		);
	}

	if (isUnsigned) {
		const max = (1n << BigInt(bits)) - 1n;
		if (num < 0n || num > max) {
			throw new Eip712EncodingError(
				`Value ${num} out of range for ${type} (0 to ${max})`,
				{
					code: -32602,
					context: { type, value: num, min: 0n, max },
					docsPath: DOCS_PATH,
				},
			);
		}
	} else {
		const min = -(1n << (BigInt(bits) - 1n));
		const max = (1n << (BigInt(bits) - 1n)) - 1n;
		if (num < min || num > max) {
			throw new Eip712EncodingError(
				`Value ${num} out of range for ${type} (${min} to ${max})`,
				{
					code: -32602,
					context: { type, value: num, min, max },
					docsPath: DOCS_PATH,
				},
			);
		}
		if (num < 0n) {
			num = (1n << 256n) + num;
		}
	}

	const result = new Uint8Array(32);
	let v = num;
	for (let i = 31; i >= 0; i--) {
		result[i] = Number(v & 0xffn);
		v >>= 8n;
	}
	return result;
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
		throw new Eip712EncodingError(`Invalid bytes size: ${type}`, {
			code: -32602,
			context: { type, size },
			docsPath: DOCS_PATH,
		});
	}
	if (!(value instanceof Uint8Array)) {
		throw new Eip712EncodingError(`${type} must be a Uint8Array`, {
			code: -32602,
			context: { type, valueType: typeof value },
			docsPath: DOCS_PATH,
		});
	}
	if (value.length !== size) {
		throw new Eip712EncodingError(
			`${type} must be ${size} bytes, got ${value.length}`,
			{
				code: -32602,
				context: { type, length: value.length, expected: size },
				docsPath: DOCS_PATH,
			},
		);
	}
	const result = new Uint8Array(32);
	result.set(value, 0);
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
		const isUnsigned = intMatch[1] === "u";
		const bits = intMatch[2] ? Number.parseInt(intMatch[2], 10) : 256;
		return encodeInteger(type, value, isUnsigned, bits);
	}
	if (type === "address") {
		if (!(value instanceof Uint8Array) || value.length !== 20) {
			throw new Eip712EncodingError("address must be a 20-byte Uint8Array", {
				code: -32602,
				context: {
					type,
					length: value instanceof Uint8Array ? value.length : undefined,
				},
				docsPath: DOCS_PATH,
			});
		}
		const result = new Uint8Array(32);
		result.set(value, 12);
		return result;
	}
	if (type === "bool") {
		if (typeof value !== "boolean") {
			throw new Eip712EncodingError(
				`Expected boolean for bool, got ${typeof value}`,
				{
					code: -32602,
					context: { type, valueType: typeof value },
					docsPath: DOCS_PATH,
				},
			);
		}
		const result = new Uint8Array(32);
		result[31] = value ? 1 : 0;
		return result;
	}
	if (type === "string") {
		if (typeof value !== "string") {
			throw new Eip712EncodingError(
				`Expected string for string, got ${typeof value}`,
				{
					code: -32602,
					context: { type, valueType: typeof value },
					docsPath: DOCS_PATH,
				},
			);
		}
		return keccak256(textEncoder.encode(value));
	}
	if (type === "bytes") {
		if (!(value instanceof Uint8Array)) {
			throw new Eip712EncodingError("bytes must be a Uint8Array", {
				code: -32602,
				context: { type, valueType: typeof value },
				docsPath: DOCS_PATH,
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
 */
export function EncodeValue({ keccak256, hashStruct }) {
	return function encodeValue(type, value, types) {
		const arrayMatch = type.match(/^(.+)\[(\d*)\]$/);
		if (arrayMatch) {
			const baseType = /** @type {string} */ (arrayMatch[1]);
			const fixedLenStr = arrayMatch[2];
			if (!Array.isArray(value)) {
				throw new Eip712EncodingError(`Expected array for type ${type}`, {
					code: -32602,
					context: { type, valueType: typeof value },
					docsPath: DOCS_PATH,
				});
			}
			if (fixedLenStr) {
				const expectedLen = Number.parseInt(fixedLenStr, 10);
				if (value.length !== expectedLen) {
					throw new Eip712EncodingError(
						`Expected ${expectedLen} elements for ${type}, got ${value.length}`,
						{
							code: -32602,
							context: { type, expected: expectedLen, actual: value.length },
							docsPath: DOCS_PATH,
						},
					);
				}
			}
			const concatenated = new Uint8Array(value.length * 32);
			for (let i = 0; i < value.length; i++) {
				const elem = encodeValue(
					baseType,
					/** @type {import('./EIP712Type.js').MessageValue} */ (value[i]),
					types,
				);
				concatenated.set(elem, i * 32);
			}
			return keccak256(concatenated);
		}

		if (types[type]) {
			const obj = /** @type {import('./EIP712Type.js').Message} */ (value);
			return hashStruct(type, obj, types);
		}

		const atomic = encodeAtomic(type, value, keccak256);
		if (atomic !== null) {
			return atomic;
		}

		throw new Eip712EncodingError(`Unsupported type: ${type}`, {
			code: -32602,
			context: { type, availableTypes: Object.keys(types) },
			docsPath: DOCS_PATH,
		});
	};
}
