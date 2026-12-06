/**
 * Canonicalization: every implementation output becomes a Uint8Array before
 * the zero-tolerance byte comparison. The rules are deliberately minimal:
 *
 * - `bytes`:  Uint8Array is taken as-is; a `0x` hex string is decoded to the
 *   bytes it denotes (hex digit case carries no byte information). Anything
 *   else (odd length, non-hex char, missing `0x`) throws, which the gate
 *   records as an error output and fails on unless every impl throws.
 * - `utf8`:   strings whose exact characters ARE the output (EIP-55 checksum,
 *   bytes-to-hex) are compared as UTF-8, so case differences fail the gate.
 * - `u256`:   bigint / number / hex string -> 32-byte big-endian.
 * - `bool`:   true/false -> 0x01/0x00 (non-boolean throws).
 * - `concat`: joins fields; each field is length-prefixed (u32 BE) so field
 *   boundaries can never alias.
 */

const HEX_RE = /^0x[0-9a-fA-F]*$/;

export function bytes(value: unknown): Uint8Array {
	if (value instanceof Uint8Array) return Uint8Array.from(value);
	if (typeof value === "string") {
		if (!HEX_RE.test(value) || value.length % 2 !== 0) {
			throw new Error(`canon.bytes: not an even-length 0x hex string: ${value.slice(0, 80)}`);
		}
		const out = new Uint8Array((value.length - 2) / 2);
		for (let i = 0; i < out.length; i++) {
			out[i] = Number.parseInt(value.slice(2 + i * 2, 4 + i * 2), 16);
		}
		return out;
	}
	throw new Error(`canon.bytes: unsupported output type ${describe(value)}`);
}

export function utf8(value: unknown): Uint8Array {
	if (typeof value !== "string") throw new Error(`canon.utf8: expected string, got ${describe(value)}`);
	return new TextEncoder().encode(value);
}

export function u256(value: unknown): Uint8Array {
	let n: bigint;
	if (typeof value === "bigint") n = value;
	else if (typeof value === "number" && Number.isSafeInteger(value)) n = BigInt(value);
	else if (typeof value === "string" && HEX_RE.test(value) && value.length > 2) n = BigInt(value);
	else throw new Error(`canon.u256: unsupported value ${describe(value)}`);
	if (n < 0n || n >= 1n << 256n) throw new Error(`canon.u256: out of range ${n}`);
	const out = new Uint8Array(32);
	for (let i = 31; i >= 0; i--) {
		out[i] = Number(n & 0xffn);
		n >>= 8n;
	}
	return out;
}

export function bool(value: unknown): Uint8Array {
	if (typeof value !== "boolean") throw new Error(`canon.bool: expected boolean, got ${describe(value)}`);
	return Uint8Array.of(value ? 1 : 0);
}

export function u32(value: number): Uint8Array {
	if (!Number.isInteger(value) || value < 0 || value > 0xffffffff) {
		throw new Error(`canon.u32: out of range ${value}`);
	}
	return Uint8Array.of(value >>> 24, (value >>> 16) & 0xff, (value >>> 8) & 0xff, value & 0xff);
}

export function concat(...fields: Uint8Array[]): Uint8Array {
	const total = fields.reduce((acc, f) => acc + 4 + f.length, 0);
	const out = new Uint8Array(total);
	let off = 0;
	for (const f of fields) {
		out.set(u32(f.length), off);
		out.set(f, off + 4);
		off += 4 + f.length;
	}
	return out;
}

/**
 * Canonical form of a decoded RLP tree, independent of any RLP codec:
 * byte string -> 0x00 ‖ u32 len ‖ bytes; list -> 0x01 ‖ u32 count ‖ children.
 * `leaf` maps a library's leaf representation (Uint8Array or hex) to bytes.
 */
export function tree(node: unknown, leaf: (x: unknown) => Uint8Array = bytes): Uint8Array {
	if (Array.isArray(node)) {
		const kids = node.map((k) => tree(k, leaf));
		const out = new Uint8Array(5 + kids.reduce((acc, k) => acc + k.length, 0));
		out[0] = 1;
		out.set(u32(kids.length), 1);
		let off = 5;
		for (const k of kids) {
			out.set(k, off);
			off += k.length;
		}
		return out;
	}
	const b = leaf(node);
	const out = new Uint8Array(5 + b.length);
	out.set(u32(b.length), 1);
	out.set(b, 5);
	return out;
}

export function toHex(b: Uint8Array): string {
	let s = "0x";
	for (const x of b) s += x.toString(16).padStart(2, "0");
	return s;
}

function describe(value: unknown): string {
	if (value === null) return "null";
	if (Array.isArray(value)) return "array";
	return typeof value === "object" ? (value.constructor?.name ?? "object") : typeof value;
}
