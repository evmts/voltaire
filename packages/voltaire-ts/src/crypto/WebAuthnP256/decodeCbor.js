import { InvalidAttestationError } from "./errors.js";

const MAX_DEPTH = 16;
const decoder = new TextDecoder("utf-8", { fatal: true });

/**
 * Decode one CBOR item from the subset WebAuthn uses: definite lengths, no tags
 * and no floating-point values. It accepts non-minimal integers and any map key
 * order, which the CTAP2 canonical form does not.
 *
 * @see https://www.w3.org/TR/webauthn-3/#sctn-conforming-all-classes
 * @param {Uint8Array} bytes
 * @param {number} [offset]
 * @param {number} [depth]
 * @returns {{ value: unknown, end: number }} Decoded item and the offset after it. Maps decode to `Map`.
 * @throws {InvalidAttestationError} If the input is truncated or uses another form
 */
export function decodeCbor(bytes, offset = 0, depth = 0) {
	if (depth > MAX_DEPTH) throw invalid("nesting is too deep", offset);
	const { major, argument, end } = readHead(bytes, offset);
	switch (major) {
		case 0:
			return { value: argument, end };
		case 1:
			return { value: -1 - argument, end };
		case 2:
		case 3: {
			const stop = end + argument;
			if (stop > bytes.length) throw invalid("string is truncated", offset);
			const slice = bytes.slice(end, stop);
			return { value: major === 2 ? slice : decodeText(slice, end), end: stop };
		}
		case 4:
			return decodeArray(bytes, end, argument, depth);
		case 5:
			return decodeMap(bytes, end, argument, depth);
		default:
			return { value: decodeSimple(bytes[offset], offset), end };
	}
}

/**
 * @param {string} reason
 * @param {number} offset
 */
function invalid(reason, offset) {
	return new InvalidAttestationError(`Invalid CBOR: ${reason}`, {
		context: { offset },
	});
}

/**
 * @param {Uint8Array} bytes
 * @param {number} offset
 */
function readHead(bytes, offset) {
	const initial = bytes[offset];
	if (initial === undefined) throw invalid("input is truncated", offset);
	const major = initial >> 5;
	const info = initial & 0x1f;
	if (info < 24) return { major, argument: info, end: offset + 1 };
	if (info > 27) throw invalid("length is indefinite or reserved", offset);
	const end = offset + 1 + 2 ** (info - 24);
	if (end > bytes.length) throw invalid("input is truncated", offset);
	let argument = 0;
	for (let i = offset + 1; i < end; i++) {
		argument = argument * 256 + /** @type {number} */ (bytes[i]);
	}
	if (!Number.isSafeInteger(argument)) {
		throw invalid("integer is too large", offset);
	}
	return { major, argument, end };
}

/**
 * @param {Uint8Array} bytes
 * @param {number} offset
 */
function decodeText(bytes, offset) {
	try {
		return decoder.decode(bytes);
	} catch {
		throw invalid("text is not UTF-8", offset);
	}
}

/**
 * Match the whole initial byte: longer heads carry floats or invalid values.
 *
 * @param {number | undefined} initial
 * @param {number} offset
 */
function decodeSimple(initial, offset) {
	if (initial === 0xf4) return false;
	if (initial === 0xf5) return true;
	if (initial === 0xf6) return null;
	throw invalid("unsupported item", offset);
}

/**
 * @param {Uint8Array} bytes
 * @param {number} start
 * @param {number} count
 * @param {number} depth
 */
function decodeArray(bytes, start, count, depth) {
	/** @type {unknown[]} */
	const value = [];
	let end = start;
	for (let i = 0; i < count; i++) {
		const item = decodeCbor(bytes, end, depth + 1);
		value.push(item.value);
		end = item.end;
	}
	return { value, end };
}

/**
 * @param {Uint8Array} bytes
 * @param {number} start
 * @param {number} count
 * @param {number} depth
 */
function decodeMap(bytes, start, count, depth) {
	/** @type {Map<unknown, unknown>} */
	const value = new Map();
	let end = start;
	for (let i = 0; i < count; i++) {
		const key = decodeCbor(bytes, end, depth + 1);
		if (typeof key.value !== "number" && typeof key.value !== "string") {
			throw invalid("map key is not an integer or text", end);
		}
		if (value.has(key.value)) throw invalid("map repeats a key", end);
		const item = decodeCbor(bytes, key.end, depth + 1);
		value.set(key.value, item.value);
		end = item.end;
	}
	return { value, end };
}
