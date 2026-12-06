;; ==========================================================================
;; Theorem : secp256k1_mod_ops_full_w8
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   At 8-bit width, for ALL a, b, m including m = 0: addmod and submod, with their
;;   `m == 0` early return and both `%` reductions, equal the exact modular results
;;   (a + b) mod m and (a - b) mod m (computed without wrap in 17/18 bits), return 0 for
;;   m = 0, and execute `%` only with a nonzero divisor.
;; Notes   :
;;   Reduced-width model: the algorithm is width-generic; 256-bit `%` with a symbolic
;;   divisor is not solver-feasible. Found a real bug: submod had no `m == 0` return and
;;   computed `a % 0` (division-by-zero panic); fixed to return 0 like addmod and mulmod
;;   (regression test "submod with modulus 0 returns 0 like addmod and mulmod").
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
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
;; --- [zig] packages/voltaire-zig/src/crypto/secp256k1.zig:444 (submod)
;;   | pub fn submod(a: u256, b: u256, m: u256) u256 {
;;   |     // Same contract as addmod/mulmod: modulus 0 yields 0, never `% 0`.
;;   |     if (m == 0) return 0;
;;   | 
;;   |     const a_mod = a % m;
;;   |     const b_mod = b % m;
;;   | 
;;   |     // Constant-time: select between the direct difference and the wrapped result.
;;   |     const ge = constant_time.constantTimeGteU256(a_mod, b_mod);
;;   |     const direct = a_mod -% b_mod;
;;   |     const wrapped = m -% (b_mod -% a_mod);
;;   |     return constant_time.constantTimeSelectU256(ge, direct, wrapped);
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const a (_ BitVec 8))
(declare-const b (_ BitVec 8))
(declare-const m (_ BitVec 8))
(define-fun addmodW ((a (_ BitVec 8)) (b (_ BitVec 8)) (m (_ BitVec 8))) (_ BitVec 8)
  (ite (= m #x00) #x00
  (let ((a_mod (bvurem a m)) (b_mod (bvurem b m)))
  (let ((m_minus_b (bvsub m b_mod)))
  (ite (bvuge a_mod m_minus_b) (bvsub a_mod m_minus_b) (bvadd a_mod b_mod))))))
(define-fun submodW ((a (_ BitVec 8)) (b (_ BitVec 8)) (m (_ BitVec 8))) (_ BitVec 8)
  (ite (= m #x00) #x00
  (let ((a_mod (bvurem a m)) (b_mod (bvurem b m)))
  (ite (bvuge a_mod b_mod) (bvsub a_mod b_mod) (bvsub m (bvsub b_mod a_mod))))))
(define-fun specAdd () (_ BitVec 8)
  ((_ extract 7 0) (bvurem (bvadd ((_ zero_extend 1) a) ((_ zero_extend 1) b)) ((_ zero_extend 1) m))))
(define-fun specSub () (_ BitVec 8)
  ((_ extract 7 0) (bvurem (bvsub (bvadd ((_ zero_extend 2) (bvurem a m)) ((_ zero_extend 2) m)) ((_ zero_extend 2) (bvurem b m))) ((_ zero_extend 2) m))))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (=> (not (= m #x00)) (= (addmodW a b m) specAdd))
    (=> (not (= m #x00)) (= (submodW a b m) specSub))
    (=> (= m #x00) (and (= (addmodW a b m) #x00) (= (submodW a b m) #x00))))))
(check-sat)
(exit)
