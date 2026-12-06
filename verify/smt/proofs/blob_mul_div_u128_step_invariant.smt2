;; ==========================================================================
;; Theorem : blob_mul_div_u128_step_invariant
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u128 divisors c != 0 and remainders rem < c (established by mulDivU128's
;;   `hi >= c -> null` guard and preserved by the loop): one restoring-division step
;;   (shift in the top bit of lo, track the shifted-out rem bit rem_msb, subtract c when
;;   rem_msb != 0 or rem >= c) keeps rem' < c and satisfies the exact 130-bit identity
;;   2 * rem + top_bit = q_bit * c + rem', so after 128 steps q = floor(prod / c).
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Blob/blob.zig:99 (mulDivU128)
;;   | fn mulDivU128(a: u128, b: u64, c: u128) ?u128 {
;;   |     std.debug.assert(c != 0);
;;   |     const prod: u192 = @as(u192, a) * @as(u192, b);
;;   |     const hi: u128 = @intCast(prod >> 128);
;;   |     if (hi >= c) return null;
;;   |     if (hi == 0) return @as(u128, @truncate(prod)) / c;
;;   | 
;;   |     var lo: u128 = @truncate(prod);
;;   |     var rem: u128 = hi;
;;   |     var q: u128 = 0;
;;   |     for (0..128) |_| {
;;   |         const top_bit: u128 = lo >> 127;
;;   |         lo <<= 1;
;;   |         const rem_msb: u128 = rem >> 127;
;;   |         rem = (rem << 1) | top_bit;
;;   |         q <<= 1;
;;   |         if (rem_msb != 0 or rem >= c) {
;;   |             rem -%= c;
;;   |             q |= 1;
;;   |         }
;;   |     }
;;   |     return q;
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const lo (_ BitVec 128))
(declare-const rem (_ BitVec 128))
(declare-const c (_ BitVec 128))
(define-fun topBit () (_ BitVec 128) (bvlshr lo #x0000000000000000000000000000007f))
(define-fun remMsb () (_ BitVec 128) (bvlshr rem #x0000000000000000000000000000007f))
(define-fun rem1 () (_ BitVec 128) (bvor (bvshl rem #x00000000000000000000000000000001) topBit))
(define-fun sub () Bool (or (not (= remMsb #x00000000000000000000000000000000)) (bvuge rem1 c)))
(define-fun rem2 () (_ BitVec 128) (ite sub (bvsub rem1 c) rem1))
(define-fun wide ((x (_ BitVec 128))) (_ BitVec 130) ((_ zero_extend 2) x))

;; ---- Hypotheses
; divisor nonzero (std.debug.assert(c != 0))
(assert (not (= c #x00000000000000000000000000000000)))
; invariant rem < c
(assert (bvult rem c))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvult rem2 c)
    (= (bvadd (bvmul (wide rem) (_ bv2 130)) (wide topBit)) (bvadd (ite sub (wide c) (_ bv0 130)) (wide rem2))))))
(check-sat)
(exit)
