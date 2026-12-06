;; ==========================================================================
;; Theorem : secp256k1_addmod_core_w128
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   At 128-bit width (z3 4.8.12 does not close the 256-bit query in 10 minutes; the
;;   select-and-subtract algorithm is width-generic, and secp256k1_submod_core runs at 256),
;;   for ALL modulus m != 0 and reduced operands x = a % m, y = b % m (x, y < m):
;;   `m - b_mod` never underflows and addmod returns r < m with x + y = r + m on the reduced
;;   branch (x >= m - y) and x + y = r on the summed branch, over 258 bits, i.e. exactly (a + b) mod m, including the equality case x + y == m -> 0.
;; Notes   :
;;   Compositional model: the constant-time helpers are proven equal to plain comparison and
;;   selection by ct_u256_compare_chain_equiv and ct_select_add_sub_swap_masks. The `%`
;;   reductions are the hypotheses x < m, y < m; secp256k1_mod_ops_full_w8 checks the
;;   functions including `%` at reduced width.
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
(declare-const x W128)
(declare-const y W128)
(declare-const m W128)
; secp256k1.zig addmod / submod after `a % m`, `b % m` (x = a_mod, y = b_mod).
; constantTimeGteU256 / constantTimeSelectU256 are replaced by bvuge / ite; the
; ct_u256_compare_chain_equiv and ct_select_add_sub_swap_masks theorems prove them equal.
(define-fun m_minus_b () W128 (bvsub m y))
(define-fun addmodR () W128 (ite (bvuge x m_minus_b) (bvsub x m_minus_b) (bvadd x y)))
(define-fun submodR () W128 (ite (bvuge x y) (bvsub x y) (bvsub m (bvsub y x))))
(define-fun wide ((v W128)) (_ BitVec 130) ((_ zero_extend 2) v))

;; ---- Hypotheses
; addmod early return: m != 0
(assert (not (= m #x00000000000000000000000000000000)))
; a_mod = a % m < m
(assert (bvult x m))
; b_mod = b % m < m
(assert (bvult y m))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvule y m)
    (bvult addmodR m)
    (ite (bvuge x m_minus_b) (= (bvadd (wide x) (wide y)) (bvadd (wide addmodR) (wide m))) (= (bvadd (wide x) (wide y)) (wide addmodR))))))
(check-sat)
(exit)
