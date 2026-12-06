;; ==========================================================================
;; Theorem : ct_eq_fold_equiv
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u64, u128 and u256 pairs: the XOR-and-OR-fold equality tests
;;   constantTimeEqU64, constantTimeEqU128 and (non-wasm) constantTimeEqU256 return exactly
;;   1 when the operands are equal and 0 otherwise, and constantTimeIsZeroU256(x) = [x == 0].
;;   Every truncation in the fold keeps every difference bit.
;; Notes   :
;;   On wasm32/wasm64 constantTimeEqU256 instead compares big-endian bytes with
;;   constantTimeEqBytes; that branch is pinned with the function but not modelled.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:160 (constantTimeEqU64)
;;   | fn constantTimeEqU64(a: u64, b: u64) u8 {
;;   |     const diff: u64 = a ^ b;
;;   |     const r32: u32 = @truncate(diff | (diff >> 32));
;;   |     const r16: u16 = @truncate(r32 | (r32 >> 16));
;;   |     const r8: u8 = @truncate(r16 | (r16 >> 8));
;;   |     return @intFromBool(r8 == 0);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:121 (constantTimeEqU128)
;;   | fn constantTimeEqU128(a: u128, b: u128) u8 {
;;   |     const diff: u128 = a ^ b;
;;   |     const folded: u64 = @truncate(diff | (diff >> 64));
;;   |     const r32: u32 = @truncate(folded | (folded >> 32));
;;   |     const r16: u16 = @truncate(r32 | (r32 >> 16));
;;   |     const r8: u8 = @truncate(r16 | (r16 >> 8));
;;   |     return @intFromBool(r8 == 0);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:57 (constantTimeEqU256)
;;   | pub fn constantTimeEqU256(a: u256, b: u256) u8 {
;;   |     // On wasm targets, avoid potential miscompilation of wide shifts/truncations by
;;   |     // comparing big-endian byte representations in constant time.
;;   |     if (builtin.target.cpu.arch == .wasm32 or builtin.target.cpu.arch == .wasm64) {
;;   |         var abuf: [32]u8 = undefined;
;;   |         var bbuf: [32]u8 = undefined;
;;   |         std.mem.writeInt(u256, &abuf, a, .big);
;;   |         std.mem.writeInt(u256, &bbuf, b, .big);
;;   |         return @intFromBool(constantTimeEqBytes(&abuf, &bbuf));
;;   |     }
;;   | 
;;   |     // Default implementation for non-wasm targets using XOR-folding.
;;   |     const diff: u256 = a ^ b;
;;   |     const folded: u64 = @as(u64, @truncate(diff)) |
;;   |         @as(u64, @truncate(diff >> 64)) |
;;   |         @as(u64, @truncate(diff >> 128)) |
;;   |         @as(u64, @truncate(diff >> 192));
;;   |     const r32: u32 = @truncate(folded | (folded >> 32));
;;   |     const r16: u16 = @truncate(r32 | (r32 >> 16));
;;   |     const r8: u8 = @truncate(r16 | (r16 >> 8));
;;   |     return @intFromBool(r8 == 0);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:82 (constantTimeIsZeroU256)
;;   | pub fn constantTimeIsZeroU256(a: u256) u8 {
;;   |     return constantTimeEqU256(a, 0);
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const a64 (_ BitVec 64))
(declare-const b64 (_ BitVec 64))
(declare-const a128 (_ BitVec 128))
(declare-const b128 (_ BitVec 128))
(declare-const a256 Word)
(declare-const b256 Word)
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
    (= (ctEqU64 a64 b64) (ite (= a64 b64) #x01 #x00))
    (= (ctEqU128 a128 b128) (ite (= a128 b128) #x01 #x00))
    (= (ctEqU256 a256 b256) (ite (= a256 b256) #x01 #x00))
    (= (ctIsZeroU256 a256) (ite (= a256 #x0000000000000000000000000000000000000000000000000000000000000000) #x01 #x00)))))
(check-sat)
(exit)
