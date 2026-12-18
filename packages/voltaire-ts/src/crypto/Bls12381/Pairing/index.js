/**
 * BLS12-381 Pairing Operations
 *
 * Optimal Ate pairing implementation for BLS12-381.
 * e: G1 x G2 -> GT
 *
 * NOTE: Full pairing implementation requires Fp6, Fp12 tower extensions
 * and Miller loop computation. For production use, the native blst
 * library should be used via the Zig FFI bindings.
 *
 * This module provides the interface and simplified implementations
 * for testing and educational purposes.
 *
 * @see https://hackmd.io/@benjaminion/bls12-381 for pairing details
 * @since 0.0.0
 */

import { bls12_381 } from "@noble/curves/bls12-381.js";
import { PairingError } from "../errors.js";
import * as G1 from "../G1/index.js";
import * as G2 from "../G2/index.js";

/**
 * Convert G1PointType (projective) to noble G1 Point with subgroup check.
 * @param {import('../G1PointType.js').G1PointType} p
 */
function toNobleG1(p) {
	if (!G1.isOnCurve(p)) {
		throw new PairingError("G1 point not on curve");
	}
	if (G1.isZero(p)) return bls12_381.G1.Point.ZERO;
	const aff = G1.toAffine(p);
	const pt = bls12_381.G1.Point.fromAffine({ x: aff.x, y: aff.y });
	try {
		pt.assertValidity();
	} catch (error) {
		throw new PairingError(
			`G1 point not in prime-order subgroup: ${error instanceof Error ? error.message : String(error)}`,
		);
	}
	return pt;
}

/**
 * Convert G2PointType (projective) to noble G2 Point with subgroup check.
 * @param {import('../G2PointType.js').G2PointType} q
 */
function toNobleG2(q) {
	if (!G2.isOnCurve(q)) {
		throw new PairingError("G2 point not on curve");
	}
	if (G2.isZero(q)) return bls12_381.G2.Point.ZERO;
	const aff = G2.toAffine(q);
	const pt = bls12_381.G2.Point.fromAffine({
		x: { c0: aff.x.c0, c1: aff.x.c1 },
		y: { c0: aff.y.c0, c1: aff.y.c1 },
	});
	try {
		pt.assertValidity();
	} catch (error) {
		throw new PairingError(
			`G2 point not in prime-order subgroup: ${error instanceof Error ? error.message : String(error)}`,
		);
	}
	return pt;
}

/**
 * Pairing check: verify that product of pairings equals identity
 * e(P1, Q1) * e(P2, Q2) * ... * e(Pn, Qn) = 1
 *
 * This is the core operation used in BLS signature verification.
 *
 * @param {Array<[import('../G1PointType.js').G1PointType, import('../G2PointType.js').G2PointType]>} pairs - Array of (G1, G2) point pairs
 * @returns {boolean} True if pairing product equals identity
 * @throws {PairingError} If any point is invalid
 */
export function pairingCheck(pairs) {
	if (pairs.length === 0) {
		return true;
	}

	/** @type {Array<{ g1: ReturnType<typeof toNobleG1>; g2: ReturnType<typeof toNobleG2> }>} */
	const nonZeroPairs = [];
	for (const [p1, p2] of pairs) {
		const g1 = toNobleG1(p1);
		const g2 = toNobleG2(p2);
		if (
			!g1.equals(bls12_381.G1.Point.ZERO) &&
			!g2.equals(bls12_381.G2.Point.ZERO)
		) {
			nonZeroPairs.push({ g1, g2 });
		}
	}

	if (nonZeroPairs.length === 0) {
		return true;
	}

	const product = bls12_381.pairingBatch(nonZeroPairs);
	return bls12_381.fields.Fp12.eql(product, bls12_381.fields.Fp12.ONE);
}

/**
 * Compute single pairing e(P, Q) in GT (Fp12)
 *
 * @param {import('../G1PointType.js').G1PointType} p - G1 point
 * @param {import('../G2PointType.js').G2PointType} q - G2 point
 * @returns {ReturnType<typeof bls12_381.pairing>} Pairing result in GT (Fp12)
 * @throws {PairingError} If either point is invalid
 */
export function pair(p, q) {
	const g1 = toNobleG1(p);
	const g2 = toNobleG2(q);
	if (
		g1.equals(bls12_381.G1.Point.ZERO) ||
		g2.equals(bls12_381.G2.Point.ZERO)
	) {
		return bls12_381.fields.Fp12.ONE;
	}
	return bls12_381.pairing(g1, g2);
}

/**
 * Verify BLS signature using pairing check
 * Verifies: e(signature, G2_generator) = e(H(message), publicKey)
 * Equivalent to: e(signature, G2_gen) * e(-H(msg), pubKey) = 1
 *
 * @param {import('../G1PointType.js').G1PointType} signature - Signature (G1 point)
 * @param {import('../G2PointType.js').G2PointType} publicKey - Public key (G2 point)
 * @param {import('../G1PointType.js').G1PointType} messagePoint - Hashed message (G1 point)
 * @returns {boolean} True if signature is valid
 * @throws {PairingError}
 */
export function verifySignature(signature, publicKey, messagePoint) {
	const g2Gen = G2.generator();
	const negMessage = G1.negate(messagePoint);

	return pairingCheck([
		[signature, g2Gen],
		[negMessage, publicKey],
	]);
}

/**
 * Verify aggregate BLS signature (same message)
 * All signers signed the same message.
 *
 * @param {import('../G1PointType.js').G1PointType} aggregatedSignature - Aggregated signature (G1 point)
 * @param {import('../G2PointType.js').G2PointType} aggregatedPublicKey - Aggregated public key (G2 point)
 * @param {import('../G1PointType.js').G1PointType} messagePoint - Hashed message (G1 point)
 * @returns {boolean} True if aggregate signature is valid
 * @throws {PairingError}
 */
export function verifyAggregateSignature(
	aggregatedSignature,
	aggregatedPublicKey,
	messagePoint,
) {
	return verifySignature(
		aggregatedSignature,
		aggregatedPublicKey,
		messagePoint,
	);
}

/**
 * Batch verify multiple BLS signatures on different messages
 *
 * @param {Array<{signature: import('../G1PointType.js').G1PointType, publicKey: import('../G2PointType.js').G2PointType, messagePoint: import('../G1PointType.js').G1PointType}>} items - Array of signature verification items
 * @returns {boolean} True if all signatures are valid
 * @throws {PairingError}
 */
export function batchVerify(items) {
	if (items.length === 0) return true;

	const g2Gen = G2.generator();

	// Aggregate all signatures
	let aggSig = G1.infinity();
	for (const item of items) {
		aggSig = G1.add(aggSig, item.signature);
	}

	// Build pairing check: e(aggSig, G2) * prod(e(-H(msg_i), pk_i)) = 1
	/** @type {Array<[import('../G1PointType.js').G1PointType, import('../G2PointType.js').G2PointType]>} */
	const pairs = [[aggSig, g2Gen]];

	for (const item of items) {
		pairs.push([G1.negate(item.messagePoint), item.publicKey]);
	}

	return pairingCheck(pairs);
}
