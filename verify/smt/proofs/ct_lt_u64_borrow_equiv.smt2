;; ==========================================================================
;; Theorem : ct_lt_u64_borrow_equiv
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u64 a, b: the BearSSL-style borrow formula of constantTimeLtU64 returns
;;   exactly 1 when a < b and 0 otherwise, constantTimeLteU64 returns exactly [a <= b],
;;   and the operand of its u8 subtraction `1 - constantTimeLtU64(b, a)` is at most 1,
;;   so the subtraction can never trap.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:170 (constantTimeLtU64)
;;   | fn constantTimeLtU64(a: u64, b: u64) u8 {
;;   |     // For unsigned comparison: a < b
;;   |     // We use the borrow-detection formula from BearSSL:
;;   |     // borrow = ((NOT(a) AND b) OR ((NOT(a XOR b)) AND (a - b))) >> 63
;;   |     //
;;   |     // Simplified equivalent using fewer operations:
;;   |     // a < b iff the "borrow" from (a - b) would be 1
;;   |     // We detect borrow by: ((~a & b) | ((~(a ^ b)) & (a - b))) >> 63
;;   |     //
;;   |     // But the cleanest constant-time formula is:
;;   |     // borrow = (((a ^ b) ^ (a - b)) & (a ^ b)) >> 63
;;   |     // This works because when a < b, the subtraction wraps and the XOR pattern differs.
;;   |     //
;;   |     // Actually, simplest correct approach for unsigned:
;;   |     // a < b iff (a - b) has a borrow, which we detect via:
;;   |     // ~a AND b (b has bits set where a doesn't) OR
;;   |     // ~(a XOR b) AND (a - b) (same high bits but subtraction wrapped)
;;   | 
;;   |     const diff = a -% b;
;;   |     const not_a = ~a;
;;   | 
;;   |     // Borrow detection: if a < b, the borrow propagates
;;   |     // borrow = (~a & b) | (~(a ^ b) & diff)
;;   |     // This gives 1 in high bit when a < b
;;   |     const term1 = not_a & b;
;;   |     const term2 = ~(a ^ b) & diff;
;;   |     const borrow = term1 | term2;
;;   | 
;;   |     return @truncate(borrow >> 63);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:202 (constantTimeLteU64)
;;   | fn constantTimeLteU64(a: u64, b: u64) u8 {
;;   |     // a <= b iff NOT(b < a)
;;   |     return 1 - constantTimeLtU64(b, a);
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const a (_ BitVec 64))
(declare-const b (_ BitVec 64))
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

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= (ctLtU64 a b) (ite (bvult a b) #x01 #x00))
    (= (ctLteU64 a b) (ite (bvule a b) #x01 #x00))
    (bvule (ctLtU64 b a) #x01))))
(check-sat)
(exit)
