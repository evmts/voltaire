;; ==========================================================================
;; Theorem : secp256k1_submod_core
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u256 modulus m != 0 and reduced operands x = a % m, y = b % m (x, y < m):
;;   submod returns r < m with r + y = x on the direct branch (x >= y) and r + y = x + m on the
;;   wrapped branch, over 258 bits, i.e. exactly
;;   (a - b) mod m.
;; Notes   :
;;   Compositional model: the constant-time helpers are proven equal to plain comparison and
;;   selection by ct_u256_compare_chain_equiv and ct_select_add_sub_swap_masks. The `%`
;;   reductions are the hypotheses x < m, y < m; secp256k1_mod_ops_full_w8 checks the
;;   functions including `%` at reduced width.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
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

(declare-const x Word)
(declare-const y Word)
(declare-const m Word)
; secp256k1.zig addmod / submod after `a % m`, `b % m` (x = a_mod, y = b_mod).
; constantTimeGteU256 / constantTimeSelectU256 are replaced by bvuge / ite; the
; ct_u256_compare_chain_equiv and ct_select_add_sub_swap_masks theorems prove them equal.
(define-fun m_minus_b () Word (bvsub m y))
(define-fun addmodR () Word (ite (bvuge x m_minus_b) (bvsub x m_minus_b) (bvadd x y)))
(define-fun submodR () Word (ite (bvuge x y) (bvsub x y) (bvsub m (bvsub y x))))
(define-fun wide ((v Word)) (_ BitVec 258) ((_ zero_extend 2) v))

;; ---- Hypotheses
; addmod/submod early return: m != 0
(assert (not (= m #x0000000000000000000000000000000000000000000000000000000000000000)))
; a_mod = a % m < m
(assert (bvult x m))
; b_mod = b % m < m
(assert (bvult y m))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvult submodR m)
    (ite (bvuge x y) (= (bvadd (wide submodR) (wide y)) (wide x)) (= (bvadd (wide submodR) (wide y)) (bvadd (wide x) (wide m)))))))
(check-sat)
(exit)
