;; ==========================================================================
;; Theorem : uint_safe_mul_detect_w16
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   At 16-bit width, for ALL a, b: safeMul's `(a *% b) / a != b` test returns null
;;   exactly when the true product a * b (32 bits) exceeds the width, returns 0 for a zero
;;   operand, and otherwise returns the exact product.
;; Notes   :
;;   Reduced-width model: the division test is width-generic; u256 division is not solver-feasible.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Uint/numeric.zig:275 (safeMul)
;;   | pub fn safeMul(a: u256, b: u256) ?u256 {
;;   |     if (a == 0 or b == 0) return 0;
;;   |     const result = a *% b;
;;   |     return if (result / a != b) null else result;
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const a (_ BitVec 16))
(declare-const b (_ BitVec 16))
(define-fun result () (_ BitVec 16) (bvmul a b))
(define-fun isNull () Bool (and (not (or (= a #x0000) (= b #x0000))) (not (= (bvudiv result a) b))))
(define-fun prod () (_ BitVec 32) (bvmul ((_ zero_extend 16) a) ((_ zero_extend 16) b)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= isNull (bvugt prod #x0000ffff))
    (=> (not isNull) (= ((_ zero_extend 16) result) prod)))))
(check-sat)
(exit)
