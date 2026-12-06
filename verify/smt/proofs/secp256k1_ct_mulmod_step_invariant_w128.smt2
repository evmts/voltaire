;; ==========================================================================
;; Theorem : secp256k1_ct_mulmod_step_invariant_w128
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   At 128-bit width (z3 4.8.12 does not close the 256-bit query in 10 minutes; the loop
;;   body is width-generic), for ALL m != 0 and loop state result, multiplicand < m: one iteration of the
;;   ctMulmod double-and-add loop (bit = multiplier & 1; candidate = addmod(result,
;;   multiplicand, m); result = select(bit, candidate, result); multiplicand =
;;   addmod(multiplicand, multiplicand, m)) keeps result < m and multiplicand < m, and
;;     result'       = result + bit * multiplicand - k * m,  k in {0, 1},
;;     multiplicand' = 2 * multiplicand - j * m,              j in {0, 1}
;;   exactly over 130 bits. By induction over the 256 fixed iterations, result = a * b mod m.
;; Notes   :
;;   addmod's `a % m` returns its operand unchanged here because both operands are
;;   already reduced (x < m implies x % m = x); the constant-time helpers are replaced by the
;;   plain operations the ct_* theorems prove equal. secp256k1_ct_mulmod_full_w6 runs the
;;   whole loop with every `%` at reduced width.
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
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:116 (constantTimeGteU256)
;;   | pub fn constantTimeGteU256(a: u256, b: u256) u8 {
;;   |     return constantTimeLteU256(b, a);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:210 (constantTimeSelectU256)
;;   | pub fn constantTimeSelectU256(condition: u8, if_one: u256, if_zero: u256) u256 {
;;   |     // Create mask: 0 if condition is 0, all 1s if condition is 1
;;   |     const mask: u256 = @as(u256, 0) -% @as(u256, condition);
;;   |     return (if_one & mask) | (if_zero & ~mask);
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(define-sort W128 () (_ BitVec 128))
(declare-const m W128)
(declare-const res W128)
(declare-const mc W128)
(declare-const multiplier W128)
; addmod on reduced operands, constant-time helpers as bvuge / ite (see secp256k1_addmod_core)
(define-fun addmodCore ((x W128) (y W128)) W128
  (let ((m_minus_b (bvsub m y))) (ite (bvuge x m_minus_b) (bvsub x m_minus_b) (bvadd x y))))
; const bit: u8 = @truncate(multiplier & 1); result = select(bit, candidate, result)
(define-fun bitSet () Bool (= ((_ extract 0 0) multiplier) #b1))
(define-fun res2 () W128 (ite bitSet (addmodCore res mc) res))
(define-fun mc2 () W128 (addmodCore mc mc))
(define-fun wide ((v W128)) (_ BitVec 130) ((_ zero_extend 2) v))
(define-fun added () (_ BitVec 130) (ite bitSet (bvadd (wide res) (wide mc)) (wide res)))

;; ---- Hypotheses
; ctMulmod requires m > 0
(assert (not (= m #x00000000000000000000000000000000)))
; loop invariant: result < m
(assert (bvult res m))
; loop invariant: multiplicand < m
(assert (bvult mc m))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvult res2 m)
    (bvult mc2 m)
    (ite (and bitSet (bvuge res (bvsub m mc))) (= (bvadd (wide res2) (wide m)) added) (= (wide res2) added))
    (ite (bvuge mc (bvsub m mc)) (= (bvadd (wide mc2) (wide m)) (bvadd (wide mc) (wide mc))) (= (wide mc2) (bvadd (wide mc) (wide mc)))))))
(check-sat)
(exit)
