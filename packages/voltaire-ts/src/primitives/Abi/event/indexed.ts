import * as Hex from "../../Hex/index.js";
import { AbiEncodingError } from "../Errors.js";
import { encodeValue } from "../encodeValue.js";
import type { Parameter } from "../Parameter.js";

const textEncoder = new TextEncoder();
const ARRAY_TYPE_REGEX = /^(.+)\[(\d*)\]$/;

export function isHashedTopic(type: string): boolean {
	return (
		type === "string" ||
		type === "bytes" ||
		type === "tuple" ||
		type.endsWith("]")
	);
}

// Solidity places array elements and struct members in order, without offsets
// or a count. Only top-level bytes and strings can end on a partial word.
function concatenate(parts: Uint8Array[]): Uint8Array {
	const result = new Uint8Array(
		parts.reduce((sum, part) => sum + Math.ceil(part.length / 32) * 32, 0),
	);
	let offset = 0;
	for (const part of parts) {
		result.set(part, offset);
		offset += Math.ceil(part.length / 32) * 32;
	}
	return result;
}

function encodeTuple(
	components: Parameter["components"],
	value: unknown,
): Uint8Array {
	if (
		!components ||
		!value ||
		typeof value !== "object" ||
		(Array.isArray(value) && value.length !== components.length)
	) {
		throw new AbiEncodingError("Invalid indexed tuple");
	}
	return concatenate(
		components.map((component, i) => {
			const field = Array.isArray(value)
				? value[i]
				: (value as Record<string, unknown>)[component.name ?? i];
			if (field === undefined)
				throw new AbiEncodingError("Missing indexed tuple field");
			return encodeIndexed(component, field);
		}),
	);
}

export function encodeIndexed(param: Parameter, value: unknown): Uint8Array {
	const { type, components } = param;
	const array = ARRAY_TYPE_REGEX.exec(type);
	if (array) {
		if (
			!Array.isArray(value) ||
			(array[2] && value.length !== Number(array[2]))
		) {
			throw new AbiEncodingError(`Invalid indexed array for ${type}`);
		}
		const element = { type: array[1] as Parameter["type"], components };
		return concatenate(value.map((item) => encodeIndexed(element, item)));
	}
	if (type === "tuple") return encodeTuple(components, value);
	if (type === "string" && typeof value === "string") {
		return textEncoder.encode(value);
	}
	if (type === "bytes") {
		if (typeof value === "string") return Hex.toBytes(value as Hex.HexType);
		if (value instanceof Uint8Array) return value;
	}
	if (type === "string" || type === "bytes") {
		throw new AbiEncodingError(`Invalid indexed ${type}`);
	}
	return encodeValue(type, value, components).encoded;
}
