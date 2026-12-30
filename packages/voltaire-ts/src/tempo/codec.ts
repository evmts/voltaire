import type { AddressType } from "../primitives/Address/AddressType.js";
import type { BytesType } from "../primitives/Bytes/BytesType.js";
import { concat } from "../primitives/Bytes/concat.js";
import {
	DecodingError,
	InvalidFormatError,
	InvalidLengthError,
	InvalidRangeError,
} from "../primitives/errors/index.js";
import type { BrandedRlp } from "../primitives/Rlp/RlpType.js";
import {
	decodeBytesField,
	encodeBigintCompact,
} from "../primitives/Transaction/utils.js";

const DOCS = "/tempo#error-handling";

/** Join byte strings, branded or not. */
export function concatBytes(...parts: Uint8Array[]): Uint8Array {
	return concat(...(parts as BytesType[]));
}

/** Require a `Uint8Array`, of exactly `size` bytes when given. */
export function assertBytes(
	value: unknown,
	name: string,
	size?: number,
): asserts value is Uint8Array {
	if (
		value instanceof Uint8Array &&
		(size === undefined || value.length === size)
	) {
		return;
	}
	const expected = size === undefined ? "a Uint8Array" : `${size} bytes`;
	const actual =
		value instanceof Uint8Array ? `${value.length} bytes` : typeof value;
	throw new InvalidLengthError(`Invalid ${name}: got ${actual}`, {
		code: -32602,
		value,
		expected,
		docsPath: DOCS,
	});
}

/** Require an unsigned integer of at most `bits` bits, and at least `min`. */
export function assertUint(
	value: unknown,
	name: string,
	bits: number,
	min = 0n,
): asserts value is bigint {
	if (typeof value !== "bigint") {
		throw new InvalidFormatError(`Invalid ${name}: got ${typeof value}`, {
			code: -32602,
			value,
			expected: "a bigint",
			docsPath: DOCS,
		});
	}
	if (value < min || value >= 1n << BigInt(bits)) {
		throw new InvalidRangeError(`Invalid ${name}: ${value} is out of range`, {
			code: -32602,
			value,
			expected: `${min} to 2^${bits} - 1`,
			docsPath: DOCS,
		});
	}
}

/** RLP field for an integer. An absent one encodes like zero. */
export function encodeUint(value: bigint | undefined): Uint8Array {
	return encodeBigintCompact(value ?? 0n);
}

/** Read a byte string of exactly `size` bytes. */
export function decodeFixed(
	field: BrandedRlp | undefined,
	size: number,
	name: string,
): Uint8Array {
	const bytes = decodeBytesField(field, name);
	if (bytes.length !== size) {
		throw new DecodingError(
			`Invalid ${name}: expected ${size} bytes, got ${bytes.length}`,
			{ code: -32602, context: { field: name }, docsPath: DOCS },
		);
	}
	return bytes;
}

/** Read a 20-byte address. */
export function decodeAddressField(
	field: BrandedRlp | undefined,
	name: string,
): AddressType {
	return decodeFixed(field, 20, name) as AddressType;
}

/** Whether an optional field is missing or holds the empty string. */
export function isAbsent(field: BrandedRlp | undefined): boolean {
	return (
		field === undefined || (field.type === "bytes" && field.value.length === 0)
	);
}
