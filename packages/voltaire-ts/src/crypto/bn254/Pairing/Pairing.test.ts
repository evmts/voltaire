import { bn254 } from "@noble/curves/bn254.js";
import { describe, expect, test } from "vitest";
import { B_G2_C0, B_G2_C1, FP_MOD, FR_MOD } from "../constants.js";
import { Bn254InvalidPointError, Bn254SubgroupCheckError } from "../errors.js";
import type { Fp2 as Fp2Type } from "../Fp2.js";
import * as G1 from "../G1/index.js";
import type { G1PointType } from "../G1PointType.js";
import * as G2 from "../G2/index.js";
import type { G2PointType } from "../G2PointType.js";
import { decodeFp12 } from "./decodeFp12.js";
import { encodeFp12 } from "./encodeFp12.js";
import * as Pairing from "./index.js";

const { Fp12 } = bn254.fields;

/** Multiply two pairing results in Fp12. */
const gtMul = (a: { value: bigint }, b: { value: bigint }) => ({
	value: encodeFp12(Fp12.mul(decodeFp12(a.value), decodeFp12(b.value))),
});

/** Raise a pairing result to a power in Fp12. */
const gtPow = (a: { value: bigint }, n: bigint) => ({
	value: encodeFp12(Fp12.pow(decodeFp12(a.value), n)),
});

/** On-curve twist point outside the order-r subgroup, built without validation. */
function offSubgroupG2(): G2PointType {
	const { Fp2 } = bn254.fields;
	const b = Fp2.create({ c0: B_G2_C0, c1: B_G2_C1 });
	for (let n = 1n; n < 100n; n++) {
		const x = Fp2.create({ c0: n, c1: 0n });
		const rhs = Fp2.add(Fp2.mul(Fp2.sqr(x), x), b);
		let y: Fp2Type;
		try {
			y = Fp2.sqrt(rhs);
		} catch {
			continue;
		}
		if (!Fp2.eql(Fp2.sqr(y), rhs)) continue;
		const point = { x, y, z: { c0: 1n, c1: 0n } } as G2PointType;
		if (G2.isOnCurve(point) && !G2.isInSubgroup(point)) return point;
	}
	throw new Error("no off-subgroup G2 point found");
}

describe("optimal ate pairing over Fp12", () => {
	const p = G1.generator();
	const q = G2.generator();
	const one = Pairing.pairingResultOne();

	test("e(G1, G2) matches @noble/curves", () => {
		const expected = bn254.pairing(bn254.G1.Point.BASE, bn254.G2.Point.BASE);
		expect(Pairing.pair(p, q).value).toBe(encodeFp12(expected));
	});

	test("is non-degenerate: e(G1, G2) != 1 and has order r", () => {
		const e = Pairing.pair(p, q);
		expect(Pairing.pairingResultEqual(e, one)).toBe(false);
		expect(e.value).toBeGreaterThanOrEqual(FP_MOD);
		expect(gtPow(e, FR_MOD).value).toBe(1n);
	});

	test("infinity in either argument gives the identity 1n", () => {
		expect(Pairing.pair(G1.infinity(), q).value).toBe(1n);
		expect(Pairing.pair(p, G2.infinity()).value).toBe(1n);
		expect(Pairing.pair(G1.infinity(), G2.infinity()).value).toBe(1n);
		expect(Pairing.millerLoop(G1.infinity(), q).value).toBe(1n);
		expect(Pairing.multiPairing([]).value).toBe(1n);
	});

	test("bilinear in the first argument: e(aP + bP, Q) = e(aP, Q) * e(bP, Q)", () => {
		const aP = G1.mul(p, 3n);
		const bP = G1.mul(p, 5n);
		const lhs = Pairing.pair(G1.add(aP, bP), q);
		const rhs = gtMul(Pairing.pair(aP, q), Pairing.pair(bP, q));
		expect(lhs.value).toBe(rhs.value);
	});

	test("bilinear in the second argument: e(P, aQ + bQ) = e(P, aQ) * e(P, bQ)", () => {
		const aQ = G2.mul(q, 7n);
		const bQ = G2.mul(q, 9n);
		const lhs = Pairing.pair(p, G2.add(aQ, bQ));
		const rhs = gtMul(Pairing.pair(p, aQ), Pairing.pair(p, bQ));
		expect(lhs.value).toBe(rhs.value);
	});

	test("e(aP, bQ) = e(P, Q)^(ab) = e(abP, Q)", () => {
		const a = 7n;
		const b = 11n;
		const lhs = Pairing.pair(G1.mul(p, a), G2.mul(q, b));
		expect(lhs.value).toBe(gtPow(Pairing.pair(p, q), a * b).value);
		expect(lhs.value).toBe(Pairing.pair(G1.mul(p, a * b), q).value);
	});

	test("e(-P, Q) = e(P, -Q) = e(P, Q)^-1", () => {
		const e = Pairing.pair(p, q);
		const negP = Pairing.pair(G1.negate(p), q);
		expect(negP.value).toBe(Pairing.pair(p, G2.negate(q)).value);
		expect(gtMul(e, negP).value).toBe(1n);
	});

	test("pair = finalExponentiation(millerLoop)", () => {
		const ml = Pairing.millerLoop(p, q);
		expect(ml.value).not.toBe(Pairing.pair(p, q).value);
		expect(Pairing.finalExponentiation(ml).value).toBe(
			Pairing.pair(p, q).value,
		);
	});

	test("multiPairing is the product of the individual pairings", () => {
		const first: [G1PointType, G2PointType] = [G1.mul(p, 2n), G2.mul(q, 3n)];
		const second: [G1PointType, G2PointType] = [G1.mul(p, 5n), G2.mul(q, 7n)];
		const pairs = [first, second];
		const product = gtMul(Pairing.pair(...first), Pairing.pair(...second));
		expect(Pairing.multiPairing(pairs).value).toBe(product.value);
		expect(product.value).toBe(gtPow(Pairing.pair(p, q), 41n).value);
	});

	test("pairingCheck accepts e(aP, bQ) * e(-abP, Q) = 1", () => {
		expect(
			Pairing.pairingCheck([
				[G1.mul(p, 2n), G2.mul(q, 3n)],
				[G1.negate(G1.mul(p, 6n)), q],
			]),
		).toBe(true);
		expect(
			Pairing.pairingCheck([
				[p, q],
				[G1.negate(p), q],
			]),
		).toBe(true);
		expect(
			Pairing.pairingCheck([
				[p, q],
				[G1.mul(p, 2n), G2.mul(q, 2n)],
				[G1.mul(p, 3n), G2.negate(G2.mul(q, 3n))],
				[G1.mul(p, 4n), q],
			]),
		).toBe(true);
	});

	test("pairingCheck rejects unbalanced equations", () => {
		expect(Pairing.pairingCheck([[p, q]])).toBe(false);
		expect(
			Pairing.pairingCheck([
				[G1.mul(p, 2n), G2.mul(q, 3n)],
				[G1.negate(G1.mul(p, 5n)), q],
			]),
		).toBe(false);
		expect(
			Pairing.pairingCheck([
				[G1.mul(p, 2n), G2.mul(q, 3n)],
				[G1.mul(p, 5n), G2.mul(q, 7n)],
			]),
		).toBe(false);
	});

	test("rejects a G2 point outside the subgroup, even beside G1 infinity", () => {
		const bad = offSubgroupG2();
		expect(() => Pairing.pair(p, bad)).toThrow(Bn254SubgroupCheckError);
		expect(() => Pairing.millerLoop(p, bad)).toThrow(Bn254SubgroupCheckError);
		expect(() => Pairing.pairingCheck([[G1.infinity(), bad]])).toThrow(
			Bn254SubgroupCheckError,
		);
		expect(() =>
			Pairing.multiPairing([
				[p, q],
				[p, bad],
			]),
		).toThrow(Bn254SubgroupCheckError);
	});

	test("rejects points that are not on their curve", () => {
		const offG1 = { x: 1n, y: 3n, z: 1n } as G1PointType;
		expect(() => Pairing.pair(offG1, q)).toThrow(Bn254InvalidPointError);
		const affine = G2.toAffine(q);
		const offG2 = {
			...affine,
			y: { c0: affine.y.c0 + 1n, c1: affine.y.c1 },
		} as G2PointType;
		expect(() => Pairing.pair(p, offG2)).toThrow(Bn254InvalidPointError);
	});

	test("Fp12 integer encoding round-trips and rejects out-of-range values", () => {
		const e = Pairing.pair(p, q);
		expect(encodeFp12(decodeFp12(e.value))).toBe(e.value);
		expect(encodeFp12(Fp12.ONE)).toBe(1n);
		expect(() => decodeFp12(-1n)).toThrow("canonical Fp12");
		expect(() => decodeFp12(FP_MOD ** 12n)).toThrow("canonical Fp12");
		expect(() => Pairing.finalExponentiation({ value: -1n })).toThrow(
			"canonical Fp12",
		);
	});

	test("scalars past 64 bits and past r keep e(kP, Q) = e(P, Q)^k", () => {
		const k = 2n ** 64n + 12345678901234567890n;
		const expected = gtPow(Pairing.pair(p, q), k).value;
		expect(Pairing.pair(G1.mul(p, k), q).value).toBe(expected);
		expect(Pairing.pair(G1.mul(p, k + FR_MOD), q).value).toBe(expected);
		expect(Pairing.pair(p, G2.mul(q, k)).value).toBe(expected);
	});

	test("pairingCheck balances ten pairs and rejects one changed scalar", () => {
		const pairs = Array.from(
			{ length: 9 },
			(_, i): [G1PointType, G2PointType] => [G1.mul(p, BigInt(i + 1)), q],
		);
		// 1 + 2 + ... + 9 = 45
		expect(Pairing.pairingCheck([...pairs, [G1.mul(p, -45n), q]])).toBe(true);
		expect(Pairing.pairingCheck([...pairs, [G1.mul(p, -44n), q]])).toBe(false);
	});

	test("infinity pairs leave a product unchanged", () => {
		const infinities: Array<[G1PointType, G2PointType]> = [
			[G1.infinity(), q],
			[p, G2.infinity()],
			[G1.infinity(), G2.infinity()],
		];
		expect(Pairing.pairingCheck(infinities)).toBe(true);
		expect(Pairing.multiPairing([...infinities, [p, q]]).value).toBe(
			Pairing.pair(p, q).value,
		);
	});
});
