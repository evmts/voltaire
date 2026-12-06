;; ==========================================================================
;; Theorem : word_count_exact_ceiling_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL 64-bit byte counts b: wordCount(b) = b / 32 + (b % 32 != 0) equals the exact
;;   ceil(b / 32) computed without wrap in 65 bits, for every b including the top 31
;;   values, and never overflows.
;; Notes   :
;;   Found a real bug: the old overflow guard returned maxInt(usize) / 32 for every
;;   b > maxInt(usize) - 31, one word less than ceil(b / 32). Fixed to the exact
;;   division-and-remainder form (regression test "wordCount is the exact ceiling for the
;;   top 64 usize values").
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/GasConstants/gas_constants.zig:529 (wordCount)
;;   | pub inline fn wordCount(bytes: usize) usize {
;;   |     // Exact ceil(bytes / 32) for every usize: no `bytes + 31` that could wrap.
;;   |     // (verify/smt word_count_exact_ceiling)
;;   |     return bytes / 32 + @intFromBool(bytes % 32 != 0);
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const b (_ BitVec 64))
(define-fun wc () (_ BitVec 64) (bvadd (bvudiv b #x0000000000000020) (ite (not (= (bvurem b #x0000000000000020) #x0000000000000000)) #x0000000000000001 #x0000000000000000)))
(define-fun ceilExact () (_ BitVec 65) (bvudiv (bvadd ((_ zero_extend 1) b) (_ bv31 65)) (_ bv32 65)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (= ((_ zero_extend 1) wc) ceilExact)))
(check-sat)
(exit)
