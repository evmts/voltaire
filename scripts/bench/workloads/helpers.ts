import type { Env } from "../env.ts";
import { bytes, u256 } from "../canon.ts";
import { IMPL_LABELS, type Impl, type ImplKey, type ImplSlot } from "../types.ts";

export type Spec<I> = Omit<Impl<I>, "key" | "name"> & { name?: string };

/**
 * One implementation slot. Returns null when the family was not requested
 * (cold-phase child), an UnavailableImpl when it was requested but failed to
 * load (or `make` returns a reason string), else the implementation.
 */
export function slot<I>(env: Env, key: ImplKey, make: () => Spec<I> | string): ImplSlot<I> | null {
	if (!env.keys.has(key)) return null;
	const missing = env.missing[key];
	if (missing) return { key, name: IMPL_LABELS[key], unavailable: missing };
	const spec = make();
	if (typeof spec === "string") return { key, name: IMPL_LABELS[key], unavailable: spec };
	return { key, name: spec.name ?? IMPL_LABELS[key], ...spec };
}

export function slots<I>(...items: (ImplSlot<I> | null)[]): ImplSlot<I>[] {
	return items.filter((s): s is ImplSlot<I> => s !== null);
}

export function must<T>(x: T | null | undefined, what: string): T {
	if (x === null || x === undefined) throw new Error(`${what} not loaded`);
	return x;
}

/** 32-byte scalar from Uint8Array(32) / bigint / hex. */
export function scalar(x: unknown): Uint8Array {
	if (x instanceof Uint8Array) {
		if (x.length !== 32) throw new Error(`scalar: expected 32 bytes, got ${x.length}`);
		return Uint8Array.from(x);
	}
	return u256(x);
}

/**
 * Canonical recoverable signature: r(32) ‖ s(32) ‖ yParity(1).
 * Normalizes v ∈ {27, 28} to yParity ∈ {0, 1} (representation only).
 */
export function sig65(r: unknown, s: unknown, v: unknown): Uint8Array {
	const n = typeof v === "bigint" ? Number(v) : v;
	if (typeof n !== "number" || ![0, 1, 27, 28].includes(n)) throw new Error(`sig65: bad v/yParity ${String(v)}`);
	const out = new Uint8Array(65);
	out.set(scalar(r), 0);
	out.set(scalar(s), 32);
	out[64] = n >= 27 ? n - 27 : n;
	return out;
}

/** Uncompressed SEC1 public key 0x04 ‖ x ‖ y; accepts raw 64-byte x ‖ y (Voltaire's shape). */
export function pub65(x: unknown): Uint8Array {
	const b = bytes(x);
	if (b.length === 64) return Uint8Array.of(4, ...b);
	if (b.length === 65 && b[0] === 4) return b;
	throw new Error(`pub65: expected 64 or 65 (0x04-prefixed) bytes, got ${b.length}`);
}

export function hex(b: Uint8Array): `0x${string}` {
	let s = "0x";
	for (const x of b) s += x.toString(16).padStart(2, "0");
	return s as `0x${string}`;
}
