;; ==========================================================================
;; Theorem : ct_select_add_sub_swap_masks
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u256 x, y and conditions c in {0, 1} (the only values the comparison
;;   helpers return, by ct_u256_compare_chain_equiv): the mask `0 -% c` is all-ones or
;;   all-zeros, so constantTimeSelectU256(c, x, y) = (c == 1 ? x : y),
;;   constantTimeAddU256(c, x, y) = x +% (c == 1 ? y : 0),
;;   constantTimeSubU256(c, x, y) = x -% (c == 1 ? y : 0), and constantTimeSwapU256
;;   exchanges x and y exactly when c == 1.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:210 (constantTimeSelectU256)
;;   | pub fn constantTimeSelectU256(condition: u8, if_one: u256, if_zero: u256) u256 {
;;   |     // Create mask: 0 if condition is 0, all 1s if condition is 1
;;   |     const mask: u256 = @as(u256, 0) -% @as(u256, condition);
;;   |     return (if_one & mask) | (if_zero & ~mask);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:280 (constantTimeAddU256)
;;   | pub fn constantTimeAddU256(condition: u8, a: u256, b: u256) u256 {
;;   |     const masked_b = b & (@as(u256, 0) -% @as(u256, condition));
;;   |     return a +% masked_b;
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:289 (constantTimeSubU256)
;;   | pub fn constantTimeSubU256(condition: u8, a: u256, b: u256) u256 {
;;   |     const masked_b = b & (@as(u256, 0) -% @as(u256, condition));
;;   |     return a -% masked_b;
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:269 (constantTimeSwapU256)
;;   | pub fn constantTimeSwapU256(condition: u8, a: *u256, b: *u256) void {
;;   |     const mask: u256 = @as(u256, 0) -% @as(u256, condition);
;;   |     const diff = (a.* ^ b.*) & mask;
;;   |     a.* ^= diff;
;;   |     b.* ^= diff;
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const c (_ BitVec 8))
(declare-const x Word)
(declare-const y Word)
; ---- crypto/constant_time.zig transcribed (non-wasm branch of constantTimeEqU256)
(define-fun ctEqU64 ((a (_ BitVec 64)) (b (_ BitVec 64))) (_ BitVec 8)
  (let ((diff (bvxor a b)))
  (let ((r32 ((_ extract 31 0) (bvor diff (bvlshr diff #x0000000000000020)))))
  (let ((r16 ((_ extract 15 0) (bvor r32 (bvlshr r32 #x00000010)))))
  (let ((r8 ((_ extract 7 0) (bvor r16 (bvlshr r16 #x0008)))))
  (ite (= r8 #x00) #x01 #x00))))))
; borrow = (~a & b) | (~(a ^ b) & (a -% b)); return @truncate(borrow >> 63)
(define-fun ctLtU64 ((a (_ BitVec 64)) (b (_ BitVec 64))) (_ BitVec 8)
  (let ((diff (bvsub a b)) (not_a (bvnot a)))
  (let ((term1 (bvand not_a b)) (term2 (bvand (bvnot (bvxor a b)) diff)))
  ((_ extract 7 0) (bvlshr (bvor term1 term2) #x000000000000003f)))))
; 1 - constantTimeLtU64(b, a)   (u8 subtraction; Zig traps if it underflows)
(define-fun ctLteU64 ((a (_ BitVec 64)) (b (_ BitVec 64))) (_ BitVec 8)
  (bvsub #x01 (ctLtU64 b a)))
(define-fun ctEqU128 ((a (_ BitVec 128)) (b (_ BitVec 128))) (_ BitVec 8)
  (let ((diff (bvxor a b)))
  (let ((folded ((_ extract 63 0) (bvor diff (bvlshr diff #x00000000000000000000000000000040)))))
  (let ((r32 ((_ extract 31 0) (bvor folded (bvlshr folded #x0000000000000020)))))
  (let ((r16 ((_ extract 15 0) (bvor r32 (bvlshr r32 #x00000010)))))
  (let ((r8 ((_ extract 7 0) (bvor r16 (bvlshr r16 #x0008)))))
  (ite (= r8 #x00) #x01 #x00)))))))
(define-fun ctLtU128 ((a (_ BitVec 128)) (b (_ BitVec 128))) (_ BitVec 8)
  (let ((a_hi ((_ extract 63 0) (bvlshr a #x00000000000000000000000000000040))) (a_lo ((_ extract 63 0) a))
        (b_hi ((_ extract 63 0) (bvlshr b #x00000000000000000000000000000040))) (b_lo ((_ extract 63 0) b)))
  (bvor (ctLtU64 a_hi b_hi) (bvand (ctEqU64 a_hi b_hi) (ctLtU64 a_lo b_lo)))))
(define-fun ctLteU128 ((a (_ BitVec 128)) (b (_ BitVec 128))) (_ BitVec 8)
  (let ((a_hi ((_ extract 63 0) (bvlshr a #x00000000000000000000000000000040))) (a_lo ((_ extract 63 0) a))
        (b_hi ((_ extract 63 0) (bvlshr b #x00000000000000000000000000000040))) (b_lo ((_ extract 63 0) b)))
  (bvor (ctLtU64 a_hi b_hi) (bvand (ctEqU64 a_hi b_hi) (ctLteU64 a_lo b_lo)))))
(define-fun ctEqU256 ((a Word) (b Word)) (_ BitVec 8)
  (let ((diff (bvxor a b)))
  (let ((folded (bvor (bvor (bvor ((_ extract 63 0) diff) ((_ extract 63 0) (bvlshr diff #x0000000000000000000000000000000000000000000000000000000000000040)))
                            ((_ extract 63 0) (bvlshr diff #x0000000000000000000000000000000000000000000000000000000000000080)))
                      ((_ extract 63 0) (bvlshr diff #x00000000000000000000000000000000000000000000000000000000000000c0)))))
  (let ((r32 ((_ extract 31 0) (bvor folded (bvlshr folded #x0000000000000020)))))
  (let ((r16 ((_ extract 15 0) (bvor r32 (bvlshr r32 #x00000010)))))
  (let ((r8 ((_ extract 7 0) (bvor r16 (bvlshr r16 #x0008)))))
  (ite (= r8 #x00) #x01 #x00)))))))
(define-fun ctLteU256 ((a Word) (b Word)) (_ BitVec 8)
  (let ((a_hi ((_ extract 127 0) (bvlshr a #x0000000000000000000000000000000000000000000000000000000000000080))) (a_lo ((_ extract 127 0) a))
        (b_hi ((_ extract 127 0) (bvlshr b #x0000000000000000000000000000000000000000000000000000000000000080))) (b_lo ((_ extract 127 0) b)))
  (bvor (ctLtU128 a_hi b_hi) (bvand (ctEqU128 a_hi b_hi) (ctLteU128 a_lo b_lo)))))
(define-fun ctLtU256 ((a Word) (b Word)) (_ BitVec 8) (bvsub #x01 (ctLteU256 b a)))
(define-fun ctGteU256 ((a Word) (b Word)) (_ BitVec 8) (ctLteU256 b a))
(define-fun ctGtU256 ((a Word) (b Word)) (_ BitVec 8) (ctLtU256 b a))
(define-fun ctIsZeroU256 ((a Word)) (_ BitVec 8) (ctEqU256 a #x0000000000000000000000000000000000000000000000000000000000000000))
(define-fun ctMask ((c (_ BitVec 8))) Word (bvsub #x0000000000000000000000000000000000000000000000000000000000000000 ((_ zero_extend 248) c)))
(define-fun ctSelectU256 ((c (_ BitVec 8)) (x Word) (y Word)) Word
  (bvor (bvand x (ctMask c)) (bvand y (bvnot (ctMask c)))))
; constantTimeAddU256 / SubU256: masked_b = b & (0 -% condition)
(define-fun ctAdd () Word (bvadd x (bvand y (ctMask c))))
(define-fun ctSub () Word (bvsub x (bvand y (ctMask c))))
; constantTimeSwapU256: diff = (a ^ b) & mask; a ^= diff; b ^= diff
(define-fun swapDiff () Word (bvand (bvxor x y) (ctMask c)))
(define-fun swappedA () Word (bvxor x swapDiff))
(define-fun swappedB () Word (bvxor y swapDiff))

;; ---- Hypotheses
; condition is a comparison result: c in {0, 1}
(assert (or (= c #x00) (= c #x01)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= (ctSelectU256 c x y) (ite (= c #x01) x y))
    (= ctAdd (ite (= c #x01) (bvadd x y) x))
    (= ctSub (ite (= c #x01) (bvsub x y) x))
    (= swappedA (ite (= c #x01) y x))
    (= swappedB (ite (= c #x01) x y)))))
(check-sat)
(exit)
