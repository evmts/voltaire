;; ==========================================================================
;; Theorem : rlp_read_long_length_exact_u32
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL long-form length fields of k in [1, 8] bytes (the range
;;   rlp_prefix_classes_partition proves) and a 32-bit usize: readLongLength returns null
;;   exactly when the big-endian value of the k bytes does not fit in 32 bits, and
;;   otherwise returns that exact value.
;;   On 32-bit targets (wasm32) 5..8-byte fields with a nonzero high byte are rejected.
;; Notes   :
;;   Found a real bug: the unchecked `(total_length << 8) + byte` it replaced dropped
;;   high bytes on 32-bit usize, so wasm32 read the 5-byte length 0x01_0000_0038 as 56 and
;;   accepted a 56-byte payload. Fixed with @shlWithOverflow (regression test
;;   "RLP readLongLength reports lengths wider than the target integer").
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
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

(declare-const b1 (_ BitVec 8))
(declare-const b2 (_ BitVec 8))
(declare-const b3 (_ BitVec 8))
(declare-const b4 (_ BitVec 8))
(declare-const b5 (_ BitVec 8))
(declare-const b6 (_ BitVec 8))
(declare-const b7 (_ BitVec 8))
(declare-const b8 (_ BitVec 8))
(declare-const k (_ BitVec 8))
(define-fun rlovf1 () Bool (or false (not (= ((_ extract 31 24) #x00000000) #x00))))
(define-fun rlacc1 () (_ BitVec 32) (bvor (bvshl #x00000000 #x00000008) ((_ zero_extend 24) b1)))
(define-fun rlovf2 () Bool (or rlovf1 (not (= ((_ extract 31 24) rlacc1) #x00))))
(define-fun rlacc2 () (_ BitVec 32) (bvor (bvshl rlacc1 #x00000008) ((_ zero_extend 24) b2)))
(define-fun rlovf3 () Bool (or rlovf2 (not (= ((_ extract 31 24) rlacc2) #x00))))
(define-fun rlacc3 () (_ BitVec 32) (bvor (bvshl rlacc2 #x00000008) ((_ zero_extend 24) b3)))
(define-fun rlovf4 () Bool (or rlovf3 (not (= ((_ extract 31 24) rlacc3) #x00))))
(define-fun rlacc4 () (_ BitVec 32) (bvor (bvshl rlacc3 #x00000008) ((_ zero_extend 24) b4)))
(define-fun rlovf5 () Bool (or rlovf4 (not (= ((_ extract 31 24) rlacc4) #x00))))
(define-fun rlacc5 () (_ BitVec 32) (bvor (bvshl rlacc4 #x00000008) ((_ zero_extend 24) b5)))
(define-fun rlovf6 () Bool (or rlovf5 (not (= ((_ extract 31 24) rlacc5) #x00))))
(define-fun rlacc6 () (_ BitVec 32) (bvor (bvshl rlacc5 #x00000008) ((_ zero_extend 24) b6)))
(define-fun rlovf7 () Bool (or rlovf6 (not (= ((_ extract 31 24) rlacc6) #x00))))
(define-fun rlacc7 () (_ BitVec 32) (bvor (bvshl rlacc6 #x00000008) ((_ zero_extend 24) b7)))
(define-fun rlovf8 () Bool (or rlovf7 (not (= ((_ extract 31 24) rlacc7) #x00))))
(define-fun rlacc8 () (_ BitVec 32) (bvor (bvshl rlacc7 #x00000008) ((_ zero_extend 24) b8)))
(define-fun exact1 () (_ BitVec 64) ((_ zero_extend 56) b1))
(define-fun exact2 () (_ BitVec 64) ((_ zero_extend 48) (concat b1 b2)))
(define-fun exact3 () (_ BitVec 64) ((_ zero_extend 40) (concat b1 b2 b3)))
(define-fun exact4 () (_ BitVec 64) ((_ zero_extend 32) (concat b1 b2 b3 b4)))
(define-fun exact5 () (_ BitVec 64) ((_ zero_extend 24) (concat b1 b2 b3 b4 b5)))
(define-fun exact6 () (_ BitVec 64) ((_ zero_extend 16) (concat b1 b2 b3 b4 b5 b6)))
(define-fun exact7 () (_ BitVec 64) ((_ zero_extend 8) (concat b1 b2 b3 b4 b5 b6 b7)))
(define-fun exact8 () (_ BitVec 64) (concat b1 b2 b3 b4 b5 b6 b7 b8))
(define-fun value () (_ BitVec 32) (ite (= k #x01) rlacc1 (ite (= k #x02) rlacc2 (ite (= k #x03) rlacc3 (ite (= k #x04) rlacc4 (ite (= k #x05) rlacc5 (ite (= k #x06) rlacc6 (ite (= k #x07) rlacc7 rlacc8))))))))
(define-fun isNull () Bool (ite (= k #x01) rlovf1 (ite (= k #x02) rlovf2 (ite (= k #x03) rlovf3 (ite (= k #x04) rlovf4 (ite (= k #x05) rlovf5 (ite (= k #x06) rlovf6 (ite (= k #x07) rlovf7 rlovf8))))))))
(define-fun exact () (_ BitVec 64) (ite (= k #x01) exact1 (ite (= k #x02) exact2 (ite (= k #x03) exact3 (ite (= k #x04) exact4 (ite (= k #x05) exact5 (ite (= k #x06) exact6 (ite (= k #x07) exact7 exact8))))))))

;; ---- Hypotheses
; length-of-length k = prefix - 0xb7 or prefix - 0xf7 is in [1, 8]
(assert (and (bvuge k #x01) (bvule k #x08)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= isNull (bvugt exact #x00000000ffffffff))
    (=> (not isNull) (= ((_ zero_extend 32) value) exact)))))
(check-sat)
(exit)
