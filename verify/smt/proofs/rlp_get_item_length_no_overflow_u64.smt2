;; ==========================================================================
;; Theorem : rlp_get_item_length_no_overflow_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL 64-bit input.len L, prefix bytes p and any readLongLength result (null or
;;   any value t): getItemLength never evaluates an overflowing or underflowing usize
;;   expression, and its result r is 0 or satisfies 1 <= r <= L with r equal to the exact
;;   header + payload length. Callers slice input[offset .. offset + r] safely.
;; Notes   :
;;   Found a real bug: getItemLength tested `input.len < 1 + length_of_length +
;;   total_length`, which overflows usize for an 8-byte length near 2^64 (an integer-overflow
;;   panic in safe builds, a wrapped length in ReleaseFast); isCanonical reaches it for every
;;   list child. Fixed to compare total_length with the remaining bytes (regression test
;;   "RLP getItemLength rejects a declared length that overflows usize").
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Rlp/Rlp.zig:787 (getItemLength)
;;   | fn getItemLength(input: []const u8) usize {
;;   |     if (input.len == 0) return 0;
;;   | 
;;   |     const prefix = input[0];
;;   | 
;;   |     // Single byte (0x00 - 0x7f)
;;   |     if (prefix <= 0x7f) {
;;   |         return 1;
;;   |     }
;;   | 
;;   |     // String 0-55 bytes (0x80 - 0xb7)
;;   |     if (prefix <= 0xb7) {
;;   |         const length = prefix - 0x80;
;;   |         if (input.len < 1 + length) return 0;
;;   |         return 1 + length;
;;   |     }
;;   | 
;;   |     // String > 55 bytes (0xb8 - 0xbf)
;;   |     if (prefix <= 0xbf) {
;;   |         const length_of_length = prefix - 0xb7;
;;   |         if (input.len < 1 + length_of_length) return 0;
;;   | 
;;   |         const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return 0;
;;   |         // Compare against the remaining bytes: `1 + length_of_length + total_length`
;;   |         // can overflow usize before the check (verify/smt rlp_get_item_length_no_overflow).
;;   |         if (total_length > input.len - 1 - length_of_length) return 0;
;;   |         return 1 + length_of_length + total_length;
;;   |     }
;;   | 
;;   |     // List 0-55 bytes (0xc0 - 0xf7)
;;   |     if (prefix <= 0xf7) {
;;   |         const length = prefix - 0xc0;
;;   |         if (input.len < 1 + length) return 0;
;;   |         return 1 + length;
;;   |     }
;;   | 
;;   |     // List > 55 bytes (0xf8 - 0xff)
;;   |     const length_of_length = prefix - 0xf7;
;;   |     if (input.len < 1 + length_of_length) return 0;
;;   | 
;;   |     const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return 0;
;;   |     if (total_length > input.len - 1 - length_of_length) return 0;
;;   |     return 1 + length_of_length + total_length;
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Rlp/Rlp.zig:776 (readLongLength)
;;   | fn readLongLength(comptime T: type, bytes: []const u8) ?T {
;;   |     var total: T = 0;
;;   |     for (bytes) |byte| {
;;   |         const shifted = @shlWithOverflow(total, 8);
;;   |         if (shifted[1] != 0) return null;
;;   |         total = shifted[0] | byte;
;;   |     }
;;   |     return total;
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const L (_ BitVec 64))
(declare-const p (_ BitVec 8))
(declare-const t (_ BitVec 64))
(declare-const tNull Bool)
(define-fun c0 () Bool (bvule p #x7f))
(define-fun c1 () Bool (and (not c0) (bvule p #xb7)))
(define-fun c2 () Bool (and (not (bvule p #xb7)) (bvule p #xbf)))
(define-fun c3 () Bool (and (not (bvule p #xbf)) (bvule p #xf7)))
(define-fun c4 () Bool (and (not (bvule p #xf7)) (bvule p #xff)))
(define-fun u ((x (_ BitVec 8))) (_ BitVec 64) ((_ zero_extend 56) x))
(define-fun wide ((x (_ BitVec 64))) (_ BitVec 66) ((_ zero_extend 2) x))
(define-fun shortLen () (_ BitVec 8) (ite c1 (bvsub p #x80) (bvsub p #xc0)))
(define-fun lol () (_ BitVec 8) (ite c2 (bvsub p #xb7) (bvsub p #xf7)))
; short forms: if (input.len < 1 + length) return 0; return 1 + length;   (u8 arithmetic)
(define-fun shortR () (_ BitVec 64) (ite (bvult L (u (bvadd #x01 shortLen))) #x0000000000000000 (u (bvadd #x01 shortLen))))
; long forms: if (input.len < 1 + lol) return 0; total = readLongLength(...) orelse return 0;
;             if (total > input.len - 1 - lol) return 0; return 1 + lol + total;
(define-fun longFits () Bool (not (bvult L (u (bvadd #x01 lol)))))
(define-fun longPass () Bool (and longFits (not tNull) (not (bvugt t (bvsub (bvsub L #x0000000000000001) (u lol))))))
(define-fun longSum () (_ BitVec 66) (bvadd (wide (u (bvadd #x01 lol))) (wide t)))
(define-fun longR () (_ BitVec 64) (ite longPass (bvadd (u (bvadd #x01 lol)) t) #x0000000000000000))
(define-fun r () (_ BitVec 64)
  (ite (= L #x0000000000000000) #x0000000000000000 (ite c0 #x0000000000000001 (ite (or c1 c3) shortR longR))))
(define-fun exactLen () (_ BitVec 66)
  (ite c0 (_ bv1 66) (ite (or c1 c3) (wide (u (bvadd #x01 shortLen))) longSum)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (=> (and (not (= L #x0000000000000000)) (or c2 c4) longFits) (bvuge (bvsub L #x0000000000000001) (u lol)))
    (=> (and (not (= L #x0000000000000000)) (or c2 c4) longPass) (bvule longSum (_ bv18446744073709551615 66)))
    (or (= r #x0000000000000000) (and (bvuge r #x0000000000000001) (bvule r L) (= (wide r) exactLen))))))
(check-sat)
(exit)
