;; ==========================================================================
;; Theorem : secp256k1_ct_mulmod_full_w6
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   At 6-bit width with 6 fixed iterations (the loop count equals the operand width, as
;;   256 does at u256), for ALL a, b and m > 0: the generic ctMulmod double-and-add loop over
;;   addmod (including every `%`) returns exactly (a * b) mod m computed in 12 bits.
;; Notes   :
;;   Reduced-width model of the generic path. The secp256k1 P and N fast paths
;;   (Fiat-Crypto field/scalar multiply) are not modelled.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/crypto/secp256k1.zig:481 (ctMulmod)
;;   | fn ctMulmod(a: u256, b: u256, m: u256) u256 {
;;   |     const a_mod = a % m;
;;   |     const b_mod = b % m;
;;   | 
;;   |     if (m == SECP256K1_P) {
;;   |         if (feFromReduced(a_mod)) |fa| {
;;   |             if (feFromReduced(b_mod)) |fb| {
;;   |                 return feToU256(fa.mul(fb));
;;   |             } else |_| {}
;;   |         } else |_| {}
;;   |     }
;;   |     if (m == SECP256K1_N) {
;;   |         if (scalarFromReduced(a_mod)) |sa| {
;;   |             if (scalarFromReduced(b_mod)) |sb| {
;;   |                 return scalarToU256(sa.mul(sb));
;;   |             } else |_| {}
;;   |         } else |_| {}
;;   |     }
;;   | 
;;   |     var result: u256 = 0;
;;   |     var multiplicand = a_mod;
;;   |     var multiplier = b_mod;
;;   | 
;;   |     // Iterate over all 256 bits regardless of value to keep the loop count fixed.
;;   |     var i: usize = 0;
;;   |     while (i < 256) : (i += 1) {
;;   |         const bit: u8 = @truncate(multiplier & 1);
;;   |         const candidate = addmod(result, multiplicand, m);
;;   |         result = constant_time.constantTimeSelectU256(bit, candidate, result);
;;   |         multiplicand = addmod(multiplicand, multiplicand, m);
;;   |         multiplier >>= 1;
;;   |     }
;;   | 
;;   |     return result;
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/secp256k1.zig:426 (addmod)
;;   | pub fn addmod(a: u256, b: u256, m: u256) u256 {
;;   |     if (m == 0) return 0;
;;   | 
;;   |     const a_mod = a % m;
;;   |     const b_mod = b % m;
;;   | 
;;   |     // Constant-time: compute both candidate results and select without branching.
;;   |     // If a_mod + b_mod >= m (i.e. a_mod >= m - b_mod), the reduced result is
;;   |     // a_mod - (m - b_mod); otherwise it is a_mod + b_mod. The equality case
;;   |     // must reduce: a_mod + b_mod == m yields 0, never m.
;;   |     const m_minus_b = m - b_mod;
;;   |     const overflow = constant_time.constantTimeGteU256(a_mod, m_minus_b);
;;   |     const reduced = a_mod -% m_minus_b;
;;   |     const summed = a_mod +% b_mod;
;;   |     return constant_time.constantTimeSelectU256(overflow, reduced, summed);
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const a (_ BitVec 6))
(declare-const b (_ BitVec 6))
(declare-const m (_ BitVec 6))
(define-fun addmodW ((a (_ BitVec 6)) (b (_ BitVec 6)) (m (_ BitVec 6))) (_ BitVec 6)
  (ite (= m (_ bv0 6)) (_ bv0 6)
  (let ((a_mod (bvurem a m)) (b_mod (bvurem b m)))
  (let ((m_minus_b (bvsub m b_mod)))
  (ite (bvuge a_mod m_minus_b) (bvsub a_mod m_minus_b) (bvadd a_mod b_mod))))))
(define-fun submodW ((a (_ BitVec 6)) (b (_ BitVec 6)) (m (_ BitVec 6))) (_ BitVec 6)
  (ite (= m (_ bv0 6)) (_ bv0 6)
  (let ((a_mod (bvurem a m)) (b_mod (bvurem b m)))
  (ite (bvuge a_mod b_mod) (bvsub a_mod b_mod) (bvsub m (bvsub b_mod a_mod))))))
(define-fun r0 () (_ BitVec 6) (_ bv0 6))
(define-fun mc0 () (_ BitVec 6) (bvurem a m))
(define-fun mp0 () (_ BitVec 6) (bvurem b m))
(define-fun r1 () (_ BitVec 6) (ite (= ((_ extract 0 0) mp0) #b1) (addmodW r0 mc0 m) r0))
(define-fun mc1 () (_ BitVec 6) (addmodW mc0 mc0 m))
(define-fun mp1 () (_ BitVec 6) (bvlshr mp0 (_ bv1 6)))
(define-fun r2 () (_ BitVec 6) (ite (= ((_ extract 0 0) mp1) #b1) (addmodW r1 mc1 m) r1))
(define-fun mc2 () (_ BitVec 6) (addmodW mc1 mc1 m))
(define-fun mp2 () (_ BitVec 6) (bvlshr mp1 (_ bv1 6)))
(define-fun r3 () (_ BitVec 6) (ite (= ((_ extract 0 0) mp2) #b1) (addmodW r2 mc2 m) r2))
(define-fun mc3 () (_ BitVec 6) (addmodW mc2 mc2 m))
(define-fun mp3 () (_ BitVec 6) (bvlshr mp2 (_ bv1 6)))
(define-fun r4 () (_ BitVec 6) (ite (= ((_ extract 0 0) mp3) #b1) (addmodW r3 mc3 m) r3))
(define-fun mc4 () (_ BitVec 6) (addmodW mc3 mc3 m))
(define-fun mp4 () (_ BitVec 6) (bvlshr mp3 (_ bv1 6)))
(define-fun r5 () (_ BitVec 6) (ite (= ((_ extract 0 0) mp4) #b1) (addmodW r4 mc4 m) r4))
(define-fun mc5 () (_ BitVec 6) (addmodW mc4 mc4 m))
(define-fun mp5 () (_ BitVec 6) (bvlshr mp4 (_ bv1 6)))
(define-fun r6 () (_ BitVec 6) (ite (= ((_ extract 0 0) mp5) #b1) (addmodW r5 mc5 m) r5))
(define-fun mc6 () (_ BitVec 6) (addmodW mc5 mc5 m))
(define-fun mp6 () (_ BitVec 6) (bvlshr mp5 (_ bv1 6)))

;; ---- Hypotheses
; ctMulmod requires m > 0
(assert (not (= m (_ bv0 6))))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (= r6 ((_ extract 5 0) (bvurem (bvmul ((_ zero_extend 6) a) ((_ zero_extend 6) b)) ((_ zero_extend 6) m))))))
(check-sat)
(exit)
