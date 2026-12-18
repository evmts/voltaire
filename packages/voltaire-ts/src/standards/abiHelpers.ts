import type { AddressType } from "../primitives/Address/AddressType.js";
import { encodeHexDigits } from "../primitives/Hex/encodeHexDigits.js";
import { parseHexByte } from "../primitives/Hex/parseHexByte.js";
import type { Uint256Type } from "../primitives/Uint/Uint256Type.js";

const MAX_UINT256 = (1n << 256n) - 1n;
const HEX_64_RE = /^[0-9a-fA-F]{64}$/;
const HEX_EVEN_RE = /^([0-9a-fA-F]{2})*$/;
const ZERO_PAD_24 = "0".repeat(24);
const textDecoder = new TextDecoder();

/**
 * Strip optional 0x/0X prefix from hex string.
 */
export function stripHexPrefix(data: string): string {
	if (typeof data !== "string") {
		throw new Error("Expected hex string");
	}
	return data.startsWith("0x") || data.startsWith("0X") ? data.slice(2) : data;
}

/**
 * Encode a validated 20-byte address as a 32-byte left-padded ABI word (64 hex chars).
 */
export function encodeAddressWord(address: AddressType): string {
	if (!(address instanceof Uint8Array) || address.length !== 20) {
		throw new Error(
			`Address must be 20 bytes, got ${address instanceof Uint8Array ? address.length : typeof address}`,
		);
	}
	return encodeHexDigits(address).padStart(64, "0");
}

/**
 * Encode a validated uint256 value as a 32-byte ABI word (64 hex chars).
 */
export function encodeUint256Word(value: bigint): string {
	if (typeof value !== "bigint" || value < 0n || value > MAX_UINT256) {
		throw new Error(`Value must be an unsigned 256-bit integer, got ${value}`);
	}
	return value.toString(16).padStart(64, "0");
}

/**
 * Validate and extract a single 32-byte ABI word (64 hex chars).
 */
export function decodeWordHex(data: string, label: string): string {
	const hex = stripHexPrefix(data);
	if (!HEX_64_RE.test(hex)) {
		throw new Error(
			`Invalid ${label}: expected 32-byte hex word, got ${hex.length} hex chars`,
		);
	}
	return hex;
}

/**
 * Decode a strict 32-byte ABI uint256 word.
 */
export function decodeUint256Word(
	data: string,
	label = "uint256",
): Uint256Type {
	const hex = decodeWordHex(data, label);
	return BigInt(`0x${hex}`) as Uint256Type;
}

/**
 * Decode a strict 32-byte ABI bool word (only 0 or 1 allowed).
 */
export function decodeBoolWord(data: string, label = "bool"): boolean {
	const val = decodeUint256Word(data, label);
	if (val !== 0n && val !== 1n) {
		throw new Error(`Invalid ${label}: expected 0 or 1, got ${val}`);
	}
	return val === 1n;
}

/**
 * Decode a strict 32-byte ABI address word (upper 12 bytes must be zero).
 */
export function decodeAddressWord(data: string, label = "address"): string {
	const hex = decodeWordHex(data, label);
	if (hex.slice(0, 24) !== ZERO_PAD_24) {
		throw new Error(`Invalid ${label}: non-zero upper 12 padding bytes`);
	}
	return `0x${hex.slice(24).toLowerCase()}`;
}

/**
 * Assert topic0 matches expected event signature (case-insensitive).
 */
export function assertEventTopic(
	topic: string | undefined,
	expected: string,
	message: string,
): void {
	if (
		typeof topic !== "string" ||
		topic.toLowerCase() !== expected.toLowerCase()
	) {
		throw new Error(message);
	}
}

/**
 * Decode a strict ABI-encoded UTF-8 string with BigInt overflow-safe bounds checks.
 */
export function decodeAbiString(data: string): string {
	const hex = stripHexPrefix(data);
	if (!HEX_EVEN_RE.test(hex) || hex.length < 128) {
		throw new Error(
			`Invalid ABI string payload: expected >= 64 bytes of valid hex, got ${hex.length} chars`,
		);
	}
	const byteLen = BigInt(hex.length / 2);
	const offset = BigInt(`0x${hex.slice(0, 64)}`);
	if (offset > byteLen - 32n) {
		throw new Error(
			`Invalid ABI string offset: ${offset} exceeds payload length ${byteLen}`,
		);
	}
	const lengthStart = Number(offset) * 2;
	const length = BigInt(`0x${hex.slice(lengthStart, lengthStart + 64)}`);
	if (offset + 32n + length > byteLen) {
		throw new Error(
			`Invalid ABI string length: ${length} exceeds remaining payload bytes`,
		);
	}
	const lenNum = Number(length);
	const dataStart = lengthStart + 64;
	const bytes = new Uint8Array(lenNum);
	for (let i = 0; i < lenNum; i++) {
		bytes[i] = parseHexByte(hex, dataStart + i * 2);
	}
	return textDecoder.decode(bytes);
}
