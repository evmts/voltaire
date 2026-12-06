;; ==========================================================================
;; Theorem : ct_u256_compare_chain_equiv
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u256 a, b: the full constant-time comparison stack used by secp256k1
;;   (constantTimeLteU256 over the u128 and u64 helpers, and LtU256 / GteU256 / GtU256
;;   derived from it) returns exactly the unsigned comparison as 0/1. Every u8
;;   subtraction `1 - x` in the stack receives x <= 1, so none can trap.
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
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:121 (constantTimeEqU128)
;;   | fn constantTimeEqU128(a: u128, b: u128) u8 {
;;   |     const diff: u128 = a ^ b;
;;   |     const folded: u64 = @truncate(diff | (diff >> 64));
;;   |     const r32: u32 = @truncate(folded | (folded >> 32));
;;   |     const r16: u16 = @truncate(r32 | (r32 >> 16));
;;   |     const r8: u8 = @truncate(r16 | (r16 >> 8));
;;   |     return @intFromBool(r8 == 0);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:131 (constantTimeLtU128)
;;   | fn constantTimeLtU128(a: u128, b: u128) u8 {
;;   |     // Split into 64-bit parts
;;   |     const a_hi: u64 = @truncate(a >> 64);
;;   |     const a_lo: u64 = @truncate(a);
;;   |     const b_hi: u64 = @truncate(b >> 64);
;;   |     const b_lo: u64 = @truncate(b);
;;   | 
;;   |     const hi_eq = constantTimeEqU64(a_hi, b_hi);
;;   |     const hi_lt = constantTimeLtU64(a_hi, b_hi);
;;   |     const lo_lt = constantTimeLtU64(a_lo, b_lo);
;;   | 
;;   |     return hi_lt | (hi_eq & lo_lt);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:146 (constantTimeLteU128)
;;   | fn constantTimeLteU128(a: u128, b: u128) u8 {
;;   |     const a_hi: u64 = @truncate(a >> 64);
;;   |     const a_lo: u64 = @truncate(a);
;;   |     const b_hi: u64 = @truncate(b >> 64);
;;   |     const b_lo: u64 = @truncate(b);
;;   | 
;;   |     const hi_eq = constantTimeEqU64(a_hi, b_hi);
;;   |     const hi_lt = constantTimeLtU64(a_hi, b_hi);
;;   |     const lo_lte = constantTimeLteU64(a_lo, b_lo);
;;   | 
;;   |     return hi_lt | (hi_eq & lo_lte);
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
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:89 (constantTimeLteU256)
;;   | pub fn constantTimeLteU256(a: u256, b: u256) u8 {
;;   |     // Split into high and low 128-bit parts
;;   |     const a_hi: u128 = @truncate(a >> 128);
;;   |     const a_lo: u128 = @truncate(a);
;;   |     const b_hi: u128 = @truncate(b >> 128);
;;   |     const b_lo: u128 = @truncate(b);
;;   | 
;;   |     // Compare high parts first
;;   |     const hi_eq = constantTimeEqU128(a_hi, b_hi);
;;   |     const hi_lt = constantTimeLtU128(a_hi, b_hi);
;;   | 
;;   |     // Compare low parts
;;   |     const lo_lte = constantTimeLteU128(a_lo, b_lo);
;;   | 
;;   |     // a <= b iff (a_hi < b_hi) OR (a_hi == b_hi AND a_lo <= b_lo)
;;   |     return hi_lt | (hi_eq & lo_lte);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:109 (constantTimeLtU256)
;;   | pub fn constantTimeLtU256(a: u256, b: u256) u8 {
;;   |     // a < b iff NOT(b <= a)
;;   |     return 1 - constantTimeLteU256(b, a);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:116 (constantTimeGteU256)
;;   | pub fn constantTimeGteU256(a: u256, b: u256) u8 {
;;   |     return constantTimeLteU256(b, a);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:296 (constantTimeGtU256)
;;   | pub fn constantTimeGtU256(a: u256, b: u256) u8 {
;;   |     return constantTimeLtU256(b, a);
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

(declare-const a Word)
(declare-const b Word)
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
    (= (ctLteU256 a b) (ite (bvule a b) #x01 #x00))
    (= (ctLtU256 a b) (ite (bvult a b) #x01 #x00))
    (= (ctGteU256 a b) (ite (bvuge a b) #x01 #x00))
    (= (ctGtU256 a b) (ite (bvugt a b) #x01 #x00))
    (bvule (ctLteU256 b a) #x01))))
(check-sat)
(exit)
