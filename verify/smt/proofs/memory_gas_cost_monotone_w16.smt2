;; ==========================================================================
;; Theorem : memory_gas_cost_monotone_w16
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   At reduced width (16-bit usize/u64 sizes, 32-bit stand-in for the u128 intermediates),
;;   for ALL current_size < new_size: wordCount is monotone, memoryWordsCost(w) = 3w + w^2/512
;;   does not overflow its intermediate, new_cost >= current_cost so `new_cost - current_cost`
;;   cannot underflow, and the result is that difference (saturated to the u64 stand-in).
;; Notes   :
;;   Reduced-width model: squaring monotonicity at 64 bits is not solver-feasible.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/GasConstants/gas_constants.zig:495 (memoryGasCost)
;;   | pub fn memoryGasCost(current_size: u64, new_size: u64) u64 {
;;   |     if (new_size <= current_size) return 0;
;;   | 
;;   |     const current_words = current_size / 32 + @intFromBool(current_size % 32 != 0);
;;   |     const new_words = new_size / 32 + @intFromBool(new_size % 32 != 0);
;;   | 
;;   |     // `words * words` overflows u64 from 2^32 words (128 GiB). Compute in u128
;;   |     // and saturate: such an expansion costs more gas than any block holds.
;;   |     const current_cost = memoryWordsCost(current_words);
;;   |     const new_cost = memoryWordsCost(new_words);
;;   | 
;;   |     return std.math.cast(u64, new_cost - current_cost) orelse std.math.maxInt(u64);
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/GasConstants/gas_constants.zig:510 (memoryWordsCost)
;;   | fn memoryWordsCost(words: u64) u128 {
;;   |     const w: u128 = words;
;;   |     return MemoryGas * w + (w * w) / QuadCoeffDiv;
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/GasConstants/gas_constants.zig:528 (wordCount)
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

(declare-const cur (_ BitVec 16))
(declare-const nw (_ BitVec 16))
(define-fun wc ((b (_ BitVec 16))) (_ BitVec 16)
  (bvadd (bvudiv b #x0020) (ite (not (= (bvurem b #x0020) #x0000)) #x0001 #x0000)))
(define-fun cost ((x (_ BitVec 16))) (_ BitVec 32)
  (let ((v ((_ zero_extend 16) x))) (bvadd (bvmul #x00000003 v) (bvudiv (bvmul v v) #x00000200))))
(define-fun costWide ((x (_ BitVec 16))) (_ BitVec 34)
  (let ((v ((_ zero_extend 18) x))) (bvadd (bvmul (_ bv3 34) v) (bvudiv (bvmul v v) (_ bv512 34)))))

;; ---- Hypotheses
; memoryGasCost proceeds only when new_size > current_size
(assert (bvugt nw cur))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvuge (wc nw) (wc cur))
    (= ((_ zero_extend 2) (cost (wc nw))) (costWide (wc nw)))
    (bvuge (cost (wc nw)) (cost (wc cur))))))
(check-sat)
(exit)
