import { describe, expect, it } from "vitest";
import { CURVE_ORDER as P256_ORDER } from "../../crypto/P256/constants.js";
import { CURVE_ORDER as K1_ORDER } from "../../crypto/Secp256k1/constants.js";
import * as Signature from "./index.js";

function toBytes32(value: bigint): Uint8Array {
	const out = new Uint8Array(32);
	let rest = value;
	for (let i = 31; i >= 0; i--) {
		out[i] = Number(rest & 0xffn);
		rest >>= 8n;
	}
	return out;
}

const r = toBytes32(1n);

function p256(s: bigint) {
	return Signature.fromP256(r, toBytes32(s));
}

function k1(s: bigint) {
	return Signature.fromSecp256k1(r, toBytes32(s), 27);
}

describe("Signature.isCanonical low-s threshold", () => {
	// Regression (verify/smt ts_signature_is_canonical_equiv): the P-256
	// threshold table was not floor(n / 2), so valid low-s P-256 signatures
	// above 0x7fffffff000000007fff...2551 were reported as high-s.
	it("accepts P-256 s = floor(n / 2), rejects floor(n / 2) + 1", () => {
		const half = P256_ORDER / 2n;
		expect(Signature.isCanonical(p256(half))).toBe(true);
		expect(Signature.isCanonical(p256(half + 1n))).toBe(false);
		const oldThreshold =
			0x7fffffff000000007fffffffffffffffbce6faada7179e84f3b9cac2fc632551n;
		expect(Signature.isCanonical(p256(oldThreshold + 1n))).toBe(true);
	});

	it("accepts secp256k1 s = floor(n / 2), rejects floor(n / 2) + 1", () => {
		const half = K1_ORDER / 2n;
		expect(Signature.isCanonical(k1(half))).toBe(true);
		expect(Signature.isCanonical(k1(half + 1n))).toBe(false);
	});

	it("normalize keeps low-s P-256 and lowers high-s P-256", () => {
		const half = P256_ORDER / 2n;
		const low = p256(half);
		expect(Signature.normalize(low)).toBe(low);
		const normalized = Signature.normalize(p256(half + 1n));
		expect(Signature.isCanonical(normalized)).toBe(true);
		const expected = toBytes32(P256_ORDER - (half + 1n));
		expect(normalized.slice(32, 64)).toEqual(expected);
	});
});
