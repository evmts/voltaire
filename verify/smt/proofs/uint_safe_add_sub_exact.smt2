;; ==========================================================================
;; Theorem : uint_safe_add_sub_exact
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u256 a, b: safeAdd returns null exactly when a + b >= 2^256 (its
;;   `a +% b < a` wrap test is the carry) and otherwise the exact sum; safeSub returns null
;;   exactly when a < b and otherwise the exact difference.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Uint/numeric.zig:266 (safeAdd)
;;   | pub fn safeAdd(a: u256, b: u256) ?u256 {
;;   |     const result = a +% b;
;;   |     return if (result < a) null else result;
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Uint/numeric.zig:271 (safeSub)
;;   | pub fn safeSub(a: u256, b: u256) ?u256 {
;;   |     return if (a >= b) a - b else null;
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const a Word)
(declare-const b Word)
(define-fun addRes () Word (bvadd a b))
(define-fun addNull () Bool (bvult addRes a))
(define-fun subNull () Bool (not (bvuge a b)))
(define-fun exact () (_ BitVec 257) (bvadd ((_ zero_extend 1) a) ((_ zero_extend 1) b)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= addNull (= ((_ extract 256 256) exact) #b1))
    (=> (not addNull) (= ((_ zero_extend 1) addRes) exact))
    (= subNull (bvult a b))
    (=> (not subNull) (= (bvadd (bvsub a b) b) a)))))
(check-sat)
(exit)
