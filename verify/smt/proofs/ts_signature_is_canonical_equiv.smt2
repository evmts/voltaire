;; ==========================================================================
;; Theorem : ts_signature_is_canonical_equiv
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL 32-byte s: TS Signature.isCanonical's byte-by-byte comparison against its
;;   hard-coded threshold tables decides exactly s <= floor(n / 2) for the curve:
;;     secp256k1: tsCanonical(s) == !(SECP256K1_N >> 1 < s), Zig validateSignature's
;;                s_gt_half_n test, with the real secp256k1 n;
;;     P-256:     tsCanonical(s) == s <= floor(n_P256 / 2).
;;   The tables are parsed from the pinned source, so a wrong table byte is a counterexample.
;; Notes   :
;;   Found a real bug: the P-256 table was 0x7fffffff000000007fff...fc632551, not
;;   floor(n / 2) = 0x7fffffff800000007fff...7e3192a8, so isCanonical rejected valid low-s
;;   P-256 signatures and normalize turned them into high-s ones. Fixed in isCanonical.js
;;   (regression test isCanonical.test.ts).
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [ts] packages/voltaire-ts/src/primitives/Signature/isCanonical.js:19 (isCanonical)
;;   | export function isCanonical(signature) {
;;   | 	// Ed25519 signatures are always canonical
;;   | 	if (signature.algorithm === "ed25519") {
;;   | 		return true;
;;   | 	}
;;   | 
;;   | 	// For ECDSA, check if s <= curve_order / 2
;;   | 	const s = signature.slice(COMPONENT_SIZE, COMPONENT_SIZE * 2);
;;   | 
;;   | 	// secp256k1 curve order / 2
;;   | 	const SECP256K1_N_DIV_2 = new Uint8Array([
;;   | 		0x7f, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
;;   | 		0xff, 0xff, 0xff, 0xff, 0x5d, 0x57, 0x6e, 0x73, 0x57, 0xa4, 0x50, 0x1d,
;;   | 		0xdf, 0xe9, 0x2f, 0x46, 0x68, 0x1b, 0x20, 0xa0,
;;   | 	]);
;;   | 
;;   | 	// P-256 curve order / 2 (floor(n / 2); verify/smt ts_signature_is_canonical_equiv)
;;   | 	const P256_N_DIV_2 = new Uint8Array([
;;   | 		0x7f, 0xff, 0xff, 0xff, 0x80, 0x00, 0x00, 0x00, 0x7f, 0xff, 0xff, 0xff,
;;   | 		0xff, 0xff, 0xff, 0xff, 0xde, 0x73, 0x7d, 0x56, 0xd3, 0x8b, 0xcf, 0x42,
;;   | 		0x79, 0xdc, 0xe5, 0x61, 0x7e, 0x31, 0x92, 0xa8,
;;   | 	]);
;;   | 
;;   | 	const threshold =
;;   | 		signature.algorithm === "secp256k1" ? SECP256K1_N_DIV_2 : P256_N_DIV_2;
;;   | 
;;   | 	// Compare s with threshold
;;   | 	for (let i = 0; i < COMPONENT_SIZE; i++) {
;;   | 		const sByte = s[i] ?? 0;
;;   | 		const thresholdByte = threshold[i] ?? 0;
;;   | 		if (sByte < thresholdByte) return true;
;;   | 		if (sByte > thresholdByte) return false;
;;   | 	}
;;   | 
;;   | 	return true; // Equal to threshold is also canonical
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/secp256k1.zig:158 (validateSignature)
;;   | fn validateSignature(r: u256, s: u256, enforce_low_s: bool) bool {
;;   |     // r and s must be in [1, n-1]
;;   |     const r_is_zero = constant_time.constantTimeIsZeroU256(r);
;;   |     const r_gte_n = constant_time.constantTimeGteU256(r, SECP256K1_N);
;;   |     const s_is_zero = constant_time.constantTimeIsZeroU256(s);
;;   |     const s_gte_n = constant_time.constantTimeGteU256(s, SECP256K1_N);
;;   | 
;;   |     // Ethereum enforces s <= n/2 to prevent malleability
;;   |     const half_n = SECP256K1_N >> 1;
;;   |     const s_gt_half_n = constant_time.constantTimeLtU256(half_n, s);
;;   | 
;;   |     // Combine all checks
;;   |     const invalid = r_is_zero | r_gte_n | s_is_zero | s_gte_n | if (enforce_low_s) s_gt_half_n else 0;
;;   |     return invalid == 0;
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const s0 (_ BitVec 8))
(declare-const s1 (_ BitVec 8))
(declare-const s2 (_ BitVec 8))
(declare-const s3 (_ BitVec 8))
(declare-const s4 (_ BitVec 8))
(declare-const s5 (_ BitVec 8))
(declare-const s6 (_ BitVec 8))
(declare-const s7 (_ BitVec 8))
(declare-const s8 (_ BitVec 8))
(declare-const s9 (_ BitVec 8))
(declare-const s10 (_ BitVec 8))
(declare-const s11 (_ BitVec 8))
(declare-const s12 (_ BitVec 8))
(declare-const s13 (_ BitVec 8))
(declare-const s14 (_ BitVec 8))
(declare-const s15 (_ BitVec 8))
(declare-const s16 (_ BitVec 8))
(declare-const s17 (_ BitVec 8))
(declare-const s18 (_ BitVec 8))
(declare-const s19 (_ BitVec 8))
(declare-const s20 (_ BitVec 8))
(declare-const s21 (_ BitVec 8))
(declare-const s22 (_ BitVec 8))
(declare-const s23 (_ BitVec 8))
(declare-const s24 (_ BitVec 8))
(declare-const s25 (_ BitVec 8))
(declare-const s26 (_ BitVec 8))
(declare-const s27 (_ BitVec 8))
(declare-const s28 (_ BitVec 8))
(declare-const s29 (_ BitVec 8))
(declare-const s30 (_ BitVec 8))
(declare-const s31 (_ BitVec 8))
(define-fun sWord () Word (concat s0 s1 s2 s3 s4 s5 s6 s7 s8 s9 s10 s11 s12 s13 s14 s15 s16 s17 s18 s19 s20 s21 s22 s23 s24 s25 s26 s27 s28 s29 s30 s31))
(define-fun tsCanonicalK1 () Bool (ite (bvult s0 #x7f) true (ite (bvugt s0 #x7f) false (ite (bvult s1 #xff) true (ite (bvugt s1 #xff) false (ite (bvult s2 #xff) true (ite (bvugt s2 #xff) false (ite (bvult s3 #xff) true (ite (bvugt s3 #xff) false (ite (bvult s4 #xff) true (ite (bvugt s4 #xff) false (ite (bvult s5 #xff) true (ite (bvugt s5 #xff) false (ite (bvult s6 #xff) true (ite (bvugt s6 #xff) false (ite (bvult s7 #xff) true (ite (bvugt s7 #xff) false (ite (bvult s8 #xff) true (ite (bvugt s8 #xff) false (ite (bvult s9 #xff) true (ite (bvugt s9 #xff) false (ite (bvult s10 #xff) true (ite (bvugt s10 #xff) false (ite (bvult s11 #xff) true (ite (bvugt s11 #xff) false (ite (bvult s12 #xff) true (ite (bvugt s12 #xff) false (ite (bvult s13 #xff) true (ite (bvugt s13 #xff) false (ite (bvult s14 #xff) true (ite (bvugt s14 #xff) false (ite (bvult s15 #xff) true (ite (bvugt s15 #xff) false (ite (bvult s16 #x5d) true (ite (bvugt s16 #x5d) false (ite (bvult s17 #x57) true (ite (bvugt s17 #x57) false (ite (bvult s18 #x6e) true (ite (bvugt s18 #x6e) false (ite (bvult s19 #x73) true (ite (bvugt s19 #x73) false (ite (bvult s20 #x57) true (ite (bvugt s20 #x57) false (ite (bvult s21 #xa4) true (ite (bvugt s21 #xa4) false (ite (bvult s22 #x50) true (ite (bvugt s22 #x50) false (ite (bvult s23 #x1d) true (ite (bvugt s23 #x1d) false (ite (bvult s24 #xdf) true (ite (bvugt s24 #xdf) false (ite (bvult s25 #xe9) true (ite (bvugt s25 #xe9) false (ite (bvult s26 #x2f) true (ite (bvugt s26 #x2f) false (ite (bvult s27 #x46) true (ite (bvugt s27 #x46) false (ite (bvult s28 #x68) true (ite (bvugt s28 #x68) false (ite (bvult s29 #x1b) true (ite (bvugt s29 #x1b) false (ite (bvult s30 #x20) true (ite (bvugt s30 #x20) false (ite (bvult s31 #xa0) true (ite (bvugt s31 #xa0) false true)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
(define-fun tsCanonicalP256 () Bool (ite (bvult s0 #x7f) true (ite (bvugt s0 #x7f) false (ite (bvult s1 #xff) true (ite (bvugt s1 #xff) false (ite (bvult s2 #xff) true (ite (bvugt s2 #xff) false (ite (bvult s3 #xff) true (ite (bvugt s3 #xff) false (ite (bvult s4 #x80) true (ite (bvugt s4 #x80) false (ite (bvult s5 #x00) true (ite (bvugt s5 #x00) false (ite (bvult s6 #x00) true (ite (bvugt s6 #x00) false (ite (bvult s7 #x00) true (ite (bvugt s7 #x00) false (ite (bvult s8 #x7f) true (ite (bvugt s8 #x7f) false (ite (bvult s9 #xff) true (ite (bvugt s9 #xff) false (ite (bvult s10 #xff) true (ite (bvugt s10 #xff) false (ite (bvult s11 #xff) true (ite (bvugt s11 #xff) false (ite (bvult s12 #xff) true (ite (bvugt s12 #xff) false (ite (bvult s13 #xff) true (ite (bvugt s13 #xff) false (ite (bvult s14 #xff) true (ite (bvugt s14 #xff) false (ite (bvult s15 #xff) true (ite (bvugt s15 #xff) false (ite (bvult s16 #xde) true (ite (bvugt s16 #xde) false (ite (bvult s17 #x73) true (ite (bvugt s17 #x73) false (ite (bvult s18 #x7d) true (ite (bvugt s18 #x7d) false (ite (bvult s19 #x56) true (ite (bvugt s19 #x56) false (ite (bvult s20 #xd3) true (ite (bvugt s20 #xd3) false (ite (bvult s21 #x8b) true (ite (bvugt s21 #x8b) false (ite (bvult s22 #xcf) true (ite (bvugt s22 #xcf) false (ite (bvult s23 #x42) true (ite (bvugt s23 #x42) false (ite (bvult s24 #x79) true (ite (bvugt s24 #x79) false (ite (bvult s25 #xdc) true (ite (bvugt s25 #xdc) false (ite (bvult s26 #xe5) true (ite (bvugt s26 #xe5) false (ite (bvult s27 #x61) true (ite (bvugt s27 #x61) false (ite (bvult s28 #x7e) true (ite (bvugt s28 #x7e) false (ite (bvult s29 #x31) true (ite (bvugt s29 #x31) false (ite (bvult s30 #x92) true (ite (bvugt s30 #x92) false (ite (bvult s31 #xa8) true (ite (bvugt s31 #xa8) false true)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= tsCanonicalK1 (not (bvult (bvlshr #xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141 #x0000000000000000000000000000000000000000000000000000000000000001) sWord)))
    (= tsCanonicalP256 (bvule sWord (bvudiv #xffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551 #x0000000000000000000000000000000000000000000000000000000000000002))))))
(check-sat)
(exit)
