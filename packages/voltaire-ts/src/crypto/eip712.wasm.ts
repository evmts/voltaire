/**
 * WASM EIP-712 Structured Data Signing
 *
 * WASM-accelerated implementation using Keccak256Wasm and Secp256k1Wasm.
 * Provides identical interface to the Noble-based implementation.
 *
 * @example
 * ```typescript
 * import { Eip712Wasm } from './eip712.wasm.js';
 *
 * // Initialize WASM
 * await Eip712Wasm.init();
 *
 * // Sign typed data
 * const signature = Eip712Wasm.signTypedData(typedData, privateKey);
 * ```
 */

import type { AddressType as BrandedAddress } from "../primitives/Address/AddressType.js";
import type { HashType } from "../primitives/Hash/index.js";
import * as loader from "../wasm-loader/loader.js";
import { constantTimeEqual } from "./ConstantTime/constantTimeEqual.js";
import type {
	Domain,
	Message,
	TypeDefinitions,
	TypedData,
	TypeProperty,
} from "./EIP712/index.js";
import {
	Eip712EncodingError,
	Eip712Error,
	Eip712InvalidMessageError,
	Eip712TypeNotFoundError,
} from "./EIP712/index.js";
import { Keccak256Wasm } from "./keccak256.wasm.js";
import { Secp256k1Wasm } from "./secp256k1.wasm.js";

// Re-export error types
export {
	Eip712EncodingError,
	Eip712Error,
	Eip712InvalidMessageError,
	Eip712TypeNotFoundError,
};

// ============================================================================
// Main Eip712Wasm Namespace
// ============================================================================

export namespace Eip712Wasm {
	// ==========================================================================
	// Core Types (same as Noble implementation)
	// ==========================================================================

	export type Signature = Secp256k1Wasm.Signature;
	export type Types = TypeDefinitions;

	// ==========================================================================
	// Domain Operations
	// ==========================================================================

	export namespace Domain {
		/**
		 * Hash domain separator
		 *
		 * @param domain - Domain separator fields
		 * @returns 32-byte domain hash
		 */
		export function hash(domain: Domain): HashType {
			const types: Types = {
				EIP712Domain: [],
			};

			const domainTypes = types.EIP712Domain;
			if (!domainTypes) throw new Error("EIP712Domain type missing");

			const mutableDomain = domainTypes as TypeProperty[];

			// Build type definition based on present fields
			if (domain.name !== undefined) {
				mutableDomain.push({ name: "name", type: "string" });
			}
			if (domain.version !== undefined) {
				mutableDomain.push({ name: "version", type: "string" });
			}
			if (domain.chainId !== undefined) {
				mutableDomain.push({ name: "chainId", type: "uint256" });
			}
			if (domain.verifyingContract !== undefined) {
				mutableDomain.push({ name: "verifyingContract", type: "address" });
			}
			if (domain.salt !== undefined) {
				mutableDomain.push({ name: "salt", type: "bytes32" });
			}

			return hashStruct("EIP712Domain", domain, types);
		}
	}

	// ==========================================================================
	// Type Operations
	// ==========================================================================

	/**
	 * Encode type string (e.g., "Mail(Person from,Person to,string contents)")
	 *
	 * @param primaryType - Name of primary type
	 * @param types - Type definitions
	 * @returns Type encoding string
	 */
	export function encodeType(primaryType: string, types: Types): string {
		const deps = new Set<string>();
		const visited = new Set<string>();

		function findDeps(typeName: string): void {
			if (visited.has(typeName) || !types[typeName]) return;
			visited.add(typeName);

			for (const field of types[typeName]) {
				const baseType = field.type.replace(/\[.*\]$/, "");
				if (types[baseType] && !visited.has(baseType)) {
					deps.add(baseType);
					findDeps(baseType);
				}
			}
		}

		findDeps(primaryType);

		const sortedDeps = Array.from(deps).sort();
		const allTypes = [primaryType, ...sortedDeps];

		return allTypes
			.map((typeName) => {
				const typeFields = types[typeName];
				if (!typeFields) return "";
				const fields = typeFields
					.map((field: TypeProperty) => `${field.type} ${field.name}`)
					.join(",");
				return `${typeName}(${fields})`;
			})
			.join("");
	}

	/**
	 * Hash type string
	 *
	 * @param primaryType - Name of primary type
	 * @param types - Type definitions
	 * @returns 32-byte type hash
	 */
	export function hashType(primaryType: string, types: Types): HashType {
		const encoded = encodeType(primaryType, types);
		return Keccak256Wasm.hashString(encoded);
	}

	// ==========================================================================
	// Value Encoding
	// ==========================================================================

	const textEncoder = new TextEncoder();

	function encodeArrayValue(
		type: string,
		value: unknown,
		types: Types,
	): Uint8Array {
		if (!Array.isArray(value)) {
			throw new Eip712EncodingError(`Expected array for type ${type}`);
		}
		const match = type.match(/^(.+)\[(\d*)\]$/);
		if (!match?.[1]) {
			throw new Eip712EncodingError(`Invalid array type: ${type}`);
		}
		const baseType = match[1];
		if (match[2]) {
			const expectedLen = Number.parseInt(match[2], 10);
			if (value.length !== expectedLen) {
				throw new Eip712EncodingError(
					`Expected ${expectedLen} elements for ${type}, got ${value.length}`,
				);
			}
		}
		const encodedElements = value.map((item) =>
			encodeValue(baseType, item, types),
		);
		const concatenated = new Uint8Array(encodedElements.length * 32);
		for (let i = 0; i < encodedElements.length; i++) {
			const elem = encodedElements[i];
			if (elem) concatenated.set(elem, i * 32);
		}
		return Keccak256Wasm.hash(concatenated) as Uint8Array;
	}

	function parseBigIntArg(type: string, value: unknown): bigint {
		if (typeof value === "bigint") return value;
		if (typeof value === "number" && Number.isInteger(value)) {
			return BigInt(value);
		}
		if (typeof value === "string" && value.trim() !== "") return BigInt(value);
		throw new Eip712EncodingError(
			`Cannot encode value of type ${typeof value} as ${type}`,
		);
	}

	function encodeIntValue(
		type: string,
		value: unknown,
		isUnsigned: boolean,
		bits: number,
	): Uint8Array {
		if (bits < 8 || bits > 256 || bits % 8 !== 0) {
			throw new Eip712EncodingError(
				`Invalid ${isUnsigned ? "uint" : "int"} size: ${bits}`,
			);
		}
		let num = parseBigIntArg(type, value);
		const shift = BigInt(bits);
		const min = isUnsigned ? 0n : -(1n << (shift - 1n));
		const max = isUnsigned ? (1n << shift) - 1n : (1n << (shift - 1n)) - 1n;
		if (num < min || num > max) {
			throw new Eip712EncodingError(
				`Value ${num} out of range for ${type} (${min} to ${max})`,
			);
		}
		if (!isUnsigned && num < 0n) num = (1n << 256n) + num;
		const result = new Uint8Array(32);
		let v = num;
		for (let i = 31; i >= 0; i--) {
			result[i] = Number(v & 0xffn);
			v >>= 8n;
		}
		return result;
	}

	function encodeFixedBytesValue(
		type: string,
		value: unknown,
		size: number,
	): Uint8Array {
		if (size < 1 || size > 32) {
			throw new Eip712EncodingError(`Invalid bytes size: ${type}`);
		}
		if (!(value instanceof Uint8Array) || value.length !== size) {
			throw new Eip712EncodingError(
				`${type} must be ${size} bytes, got ${value instanceof Uint8Array ? value.length : typeof value}`,
			);
		}
		const result = new Uint8Array(32);
		result.set(value, 0);
		return result;
	}

	function encodeAddressValue(value: unknown): Uint8Array {
		const addr =
			typeof value === "string" ? hexToBytes(value) : (value as Uint8Array);
		if (!(addr instanceof Uint8Array) || addr.length !== 20) {
			throw new Eip712EncodingError("address must be 20 bytes");
		}
		const result = new Uint8Array(32);
		result.set(addr, 12);
		return result;
	}

	/**
	 * Encode single value
	 *
	 * @param type - Solidity type string
	 * @param value - Value to encode
	 * @param types - Type definitions (for structs)
	 * @returns 32-byte encoded value
	 */
	export function encodeValue(
		type: string,
		value: unknown,
		types: Types,
	): Uint8Array {
		if (type.includes("[")) return encodeArrayValue(type, value, types);
		if (types[type]) {
			return hashStruct(type, value as Message, types) as Uint8Array;
		}
		if (type === "string") {
			return Keccak256Wasm.hash(
				textEncoder.encode(value as string),
			) as Uint8Array;
		}
		if (type === "bytes") {
			return Keccak256Wasm.hash(value as Uint8Array) as Uint8Array;
		}
		const bytesMatch = type.match(/^bytes(\d+)$/);
		if (bytesMatch?.[1]) {
			return encodeFixedBytesValue(
				type,
				value,
				Number.parseInt(bytesMatch[1], 10),
			);
		}
		if (type === "address") return encodeAddressValue(value);
		if (type === "bool") {
			if (typeof value !== "boolean") {
				throw new Eip712EncodingError(
					`Expected boolean for bool, got ${typeof value}`,
				);
			}
			const result = new Uint8Array(32);
			result[31] = value ? 1 : 0;
			return result;
		}
		const intMatch = type.match(/^(u?)int(\d*)$/);
		if (intMatch) {
			const bits = intMatch[2] ? Number.parseInt(intMatch[2], 10) : 256;
			return encodeIntValue(type, value, intMatch[1] === "u", bits);
		}
		throw new Eip712EncodingError(`Unsupported type: ${type}`);
	}

	/**
	 * Encode data for struct
	 *
	 * @param primaryType - Name of struct type
	 * @param message - Message data
	 * @param types - Type definitions
	 * @returns Encoded data
	 */
	export function encodeData(
		primaryType: string,
		message: Message,
		types: Types,
	): Uint8Array {
		const typeDef = types[primaryType];
		if (!typeDef) {
			throw new Eip712TypeNotFoundError(`Type ${primaryType} not found`);
		}

		const typeHash = hashType(primaryType, types);
		const encoded: Uint8Array[] = [typeHash];

		for (const field of typeDef) {
			const value = message[field.name];
			if (value === undefined) {
				throw new Eip712InvalidMessageError(
					`Missing field ${field.name} in ${primaryType}`,
				);
			}
			encoded.push(encodeValue(field.type, value, types));
		}

		const totalLength = encoded.reduce((sum, arr) => sum + arr.length, 0);
		const result = new Uint8Array(totalLength);
		let offset = 0;
		for (const arr of encoded) {
			result.set(arr, offset);
			offset += arr.length;
		}

		return result;
	}

	/**
	 * Hash struct
	 *
	 * @param primaryType - Name of struct type
	 * @param message - Message data
	 * @param types - Type definitions
	 * @returns 32-byte struct hash
	 */
	export function hashStruct(
		primaryType: string,
		message: Message,
		types: Types,
	): HashType {
		const encoded = encodeData(primaryType, message, types);
		return Keccak256Wasm.hash(encoded);
	}

	// ==========================================================================
	// Main Operations
	// ==========================================================================

	/**
	 * Hash typed data (EIP-712 signing hash)
	 *
	 * @param typedData - Complete typed data structure
	 * @returns 32-byte hash ready for signing
	 */
	export function hashTypedData(typedData: TypedData): HashType {
		const domainHash = Domain.hash(typedData.domain);
		const messageHash = hashStruct(
			typedData.primaryType,
			typedData.message,
			typedData.types,
		);

		// \x19\x01 || domainSeparator || hashStruct(message)
		const encoded = new Uint8Array(2 + 32 + 32);
		encoded[0] = 0x19;
		encoded[1] = 0x01;
		encoded.set(domainHash, 2);
		encoded.set(messageHash, 34);

		return Keccak256Wasm.hash(encoded);
	}

	/**
	 * Sign typed data with private key
	 *
	 * @param typedData - Typed data to sign
	 * @param privateKey - 32-byte private key
	 * @returns Signature (r, s, v)
	 */
	export function signTypedData(
		typedData: TypedData,
		privateKey: Uint8Array,
	): Signature {
		const hash = hashTypedData(typedData);
		return Secp256k1Wasm.sign(hash, privateKey);
	}

	/**
	 * Recover signer address from signature
	 *
	 * @param signature - Signature to recover from
	 * @param typedData - Typed data that was signed
	 * @returns Recovered address
	 */
	export function recoverAddress(
		signature: Signature,
		typedData: TypedData,
	): BrandedAddress {
		const hash = hashTypedData(typedData);
		const publicKey = Secp256k1Wasm.recoverPublicKey(signature, hash);

		// Derive address from public key: keccak256(publicKey)[12:]
		const pubKeyHash = Keccak256Wasm.hash(publicKey);
		return pubKeyHash.slice(12) as BrandedAddress;
	}

	/**
	 * Verify typed data signature against address
	 *
	 * @param signature - Signature to verify
	 * @param typedData - Typed data that was signed
	 * @param address - Expected signer address
	 * @returns True if signature is valid
	 */
	export function verifyTypedData(
		signature: Signature,
		typedData: TypedData,
		address: BrandedAddress,
	): boolean {
		try {
			const recovered = recoverAddress(signature, typedData);
			return constantTimeEqual(recovered, address);
		} catch {
			return false;
		}
	}

	// ==========================================================================
	// Utility Functions
	// ==========================================================================

	/**
	 * Validate typed data structure
	 */
	export function validate(typedData: TypedData): boolean {
		if (!typedData.types || !typedData.primaryType || !typedData.message) {
			return false;
		}
		if (!typedData.types[typedData.primaryType]) {
			return false;
		}
		return true;
	}

	/**
	 * Format typed data for display
	 */
	export function format(typedData: TypedData): string {
		return JSON.stringify(
			typedData,
			(_, v) => (typeof v === "bigint" ? v.toString() : v),
			2,
		);
	}

	/**
	 * Initialize WASM modules (standalone keccak256 micro-WASM + primitives WASM for secp256k1).
	 * Required before calling in browsers; Node/Bun auto-inits synchronously.
	 */
	export async function init(): Promise<void> {
		await Promise.all([Keccak256Wasm.init(), loader.loadWasm()]);
	}

	// ==========================================================================
	// Helper Functions
	// ==========================================================================

	function hexToBytes(hex: string): Uint8Array {
		const normalized = hex.startsWith("0x") ? hex.slice(2) : hex;
		const bytes = new Uint8Array(normalized.length / 2);
		for (let i = 0; i < bytes.length; i++) {
			bytes[i] = Number.parseInt(normalized.slice(i * 2, i * 2 + 2), 16);
		}
		return bytes;
	}
}

// Re-export namespace as default
export default Eip712Wasm;
