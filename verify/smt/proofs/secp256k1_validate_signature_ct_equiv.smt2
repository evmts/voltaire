;; ==========================================================================
;; Theorem : secp256k1_validate_signature_ct_equiv
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL 32-byte big-endian r and s:
;;     (1) Zig std.mem.readInt(u256, .big) and TS bytes32ToBigInt (acc << 8n | byte) read the
;;         same integers;
;;     (2) Zig validateSignature(r, s, enforce_low_s = true) (unauditedValidateSignature,
;;         recoverPubkey) == TS isValidSignature's r/s checks
;;         (r != 0, r < n, s != 0, s < n, s <= n / 2n);
;;     (3) validateSignature(r, s, false) (recoverPubkeyAllowHighS) == 1 <= r, s <= n - 1;
;;     (4) Zig `SECP256K1_N >> 1` == TS `CURVE_ORDER / 2n` == (n - 1) / 2.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/crypto/secp256k1.zig:154 (unauditedValidateSignature)
;;   | pub fn unauditedValidateSignature(r: u256, s: u256) bool {
;;   |     return validateSignature(r, s, true);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/secp256k1.zig:158 (validateSignature)
;;   | fn validateSignature(r: u256, s: u256, enforce_low_s: bool) bool {
;;   |     // r and s must be in [1, n-1]
;;   |     const r_is_zero = constant_time.constantTimeIsZeroU256(r);
;;   |     const r_gte_n = constant_time.constantTimeGteU256(r, SECP256K1_N);
;;   |     const s_is_zero = constant_time.constantTimeIsZeroU256(s);
;;   |     const s_gte_n = constant_time.constantTimeGteU256(s, SECP256K1_N);
;;   | 
;;   |     // Ethereum enforces s <= n/2 to prevent malleability
;;   |     const half_n = SECP256K1_N >> 1;
;;   |     const s_gt_half_n = constant_time.constantTimeLtU256(half_n, s);
;;   | 
;;   |     // Combine all checks
;;   |     const invalid = r_is_zero | r_gte_n | s_is_zero | s_gte_n | if (enforce_low_s) s_gt_half_n else 0;
;;   |     return invalid == 0;
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:82 (constantTimeIsZeroU256)
;;   | pub fn constantTimeIsZeroU256(a: u256) u8 {
;;   |     return constantTimeEqU256(a, 0);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:116 (constantTimeGteU256)
;;   | pub fn constantTimeGteU256(a: u256, b: u256) u8 {
;;   |     return constantTimeLteU256(b, a);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/constant_time.zig:109 (constantTimeLtU256)
;;   | pub fn constantTimeLtU256(a: u256, b: u256) u8 {
;;   |     // a < b iff NOT(b <= a)
;;   |     return 1 - constantTimeLteU256(b, a);
;;   | }
;; --- [ts] packages/voltaire-ts/src/crypto/Secp256k1/isValidSignature.js:10 (bytes32ToBigInt)
;;   | function bytes32ToBigInt(bytes) {
;;   | 	if (bytes.length !== 32) {
;;   | 		throw new InvalidSignatureError(`Expected 32 bytes, got ${bytes.length}`, {
;;   | 			code: -32001,
;;   | 			context: { length: bytes.length, expected: 32 },
;;   | 			docsPath: "/crypto/secp256k1#error-handling",
;;   | 		});
;;   | 	}
;;   | 	let result = 0n;
;;   | 	for (let i = 0; i < 32; i++) {
;;   | 		result = (result << 8n) | BigInt(bytes[i] ?? 0);
;;   | 	}
;;   | 	return result;
;;   | }
;; --- [ts] packages/voltaire-ts/src/crypto/Secp256k1/isValidSignature.js:44 (isValidSignature)
;;   | export function isValidSignature(signature) {
;;   | 	try {
;;   | 		const r = bytes32ToBigInt(signature.r);
;;   | 		const s = bytes32ToBigInt(signature.s);
;;   | 
;;   | 		// r and s must be in [1, n-1]
;;   | 		if (r === 0n || r >= CURVE_ORDER) return false;
;;   | 		if (s === 0n || s >= CURVE_ORDER) return false;
;;   | 
;;   | 		// Ethereum enforces s <= n/2 to prevent malleability
;;   | 		const halfN = CURVE_ORDER / 2n;
;;   | 		if (s > halfN) return false;
;;   | 
;;   | 		// v must be 0, 1, 27, or 28
;;   | 		if (
;;   | 			signature.v !== 0 &&
;;   | 			signature.v !== 1 &&
;;   | 			signature.v !== 27 &&
;;   | 			signature.v !== 28
;;   | 		) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		return true;
;;   | 	} catch {
;;   | 		return false;
;;   | 	}
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const r0 (_ BitVec 8))
(declare-const r1 (_ BitVec 8))
(declare-const r2 (_ BitVec 8))
(declare-const r3 (_ BitVec 8))
(declare-const r4 (_ BitVec 8))
(declare-const r5 (_ BitVec 8))
(declare-const r6 (_ BitVec 8))
(declare-const r7 (_ BitVec 8))
(declare-const r8 (_ BitVec 8))
(declare-const r9 (_ BitVec 8))
(declare-const r10 (_ BitVec 8))
(declare-const r11 (_ BitVec 8))
(declare-const r12 (_ BitVec 8))
(declare-const r13 (_ BitVec 8))
(declare-const r14 (_ BitVec 8))
(declare-const r15 (_ BitVec 8))
(declare-const r16 (_ BitVec 8))
(declare-const r17 (_ BitVec 8))
(declare-const r18 (_ BitVec 8))
(declare-const r19 (_ BitVec 8))
(declare-const r20 (_ BitVec 8))
(declare-const r21 (_ BitVec 8))
(declare-const r22 (_ BitVec 8))
(declare-const r23 (_ BitVec 8))
(declare-const r24 (_ BitVec 8))
(declare-const r25 (_ BitVec 8))
(declare-const r26 (_ BitVec 8))
(declare-const r27 (_ BitVec 8))
(declare-const r28 (_ BitVec 8))
(declare-const r29 (_ BitVec 8))
(declare-const r30 (_ BitVec 8))
(declare-const r31 (_ BitVec 8))
(declare-const s0 (_ BitVec 8))
(declare-const s1 (_ BitVec 8))
(declare-const s2 (_ BitVec 8))
(declare-const s3 (_ BitVec 8))
(declare-const s4 (_ BitVec 8))
(declare-const s5 (_ BitVec 8))
(declare-const s6 (_ BitVec 8))
(declare-const s7 (_ BitVec 8))
(declare-const s8 (_ BitVec 8))
(declare-const s9 (_ BitVec 8))
(declare-const s10 (_ BitVec 8))
(declare-const s11 (_ BitVec 8))
(declare-const s12 (_ BitVec 8))
(declare-const s13 (_ BitVec 8))
(declare-const s14 (_ BitVec 8))
(declare-const s15 (_ BitVec 8))
(declare-const s16 (_ BitVec 8))
(declare-const s17 (_ BitVec 8))
(declare-const s18 (_ BitVec 8))
(declare-const s19 (_ BitVec 8))
(declare-const s20 (_ BitVec 8))
(declare-const s21 (_ BitVec 8))
(declare-const s22 (_ BitVec 8))
(declare-const s23 (_ BitVec 8))
(declare-const s24 (_ BitVec 8))
(declare-const s25 (_ BitVec 8))
(declare-const s26 (_ BitVec 8))
(declare-const s27 (_ BitVec 8))
(declare-const s28 (_ BitVec 8))
(declare-const s29 (_ BitVec 8))
(declare-const s30 (_ BitVec 8))
(declare-const s31 (_ BitVec 8))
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
(define-fun N () Word #xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141)
; secp256k1.zig validateSignature: OR of the constant-time range flags
(define-fun validateSignature ((r Word) (s Word) (enforce Bool)) Bool
  (let ((r_is_zero (ctIsZeroU256 r)) (r_gte_n (ctGteU256 r N))
        (s_is_zero (ctIsZeroU256 s)) (s_gte_n (ctGteU256 s N))
        (half_n (bvlshr N #x0000000000000000000000000000000000000000000000000000000000000001)))
  (let ((s_gt_half_n (ctLtU256 half_n s)))
  (= (bvor (bvor (bvor (bvor r_is_zero r_gte_n) s_is_zero) s_gte_n) (ite enforce s_gt_half_n #x00)) #x00))))
(define-fun rZig () Word (concat r0 r1 r2 r3 r4 r5 r6 r7 r8 r9 r10 r11 r12 r13 r14 r15 r16 r17 r18 r19 r20 r21 r22 r23 r24 r25 r26 r27 r28 r29 r30 r31))
(define-fun sZig () Word (concat s0 s1 s2 s3 s4 s5 s6 s7 s8 s9 s10 s11 s12 s13 s14 s15 s16 s17 s18 s19 s20 s21 s22 s23 s24 s25 s26 s27 s28 s29 s30 s31))
(define-fun rTs () Word (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl #x0000000000000000000000000000000000000000000000000000000000000000 #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r0)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r1)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r2)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r3)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r4)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r5)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r6)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r7)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r8)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r9)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r10)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r11)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r12)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r13)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r14)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r15)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r16)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r17)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r18)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r19)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r20)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r21)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r22)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r23)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r24)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r25)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r26)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r27)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r28)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r29)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r30)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) r31)))
(define-fun sTs () Word (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl (bvor (bvshl #x0000000000000000000000000000000000000000000000000000000000000000 #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s0)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s1)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s2)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s3)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s4)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s5)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s6)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s7)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s8)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s9)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s10)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s11)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s12)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s13)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s14)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s15)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s16)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s17)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s18)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s19)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s20)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s21)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s22)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s23)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s24)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s25)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s26)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s27)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s28)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s29)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s30)) #x0000000000000000000000000000000000000000000000000000000000000008) ((_ zero_extend 248) s31)))
; isValidSignature.js: r === 0n || r >= CURVE_ORDER, s === 0n || s >= CURVE_ORDER, s > CURVE_ORDER / 2n
(define-fun tsValidRS () Bool
  (and (not (= rTs #x0000000000000000000000000000000000000000000000000000000000000000)) (bvult rTs N) (not (= sTs #x0000000000000000000000000000000000000000000000000000000000000000)) (bvult sTs N)
       (not (bvugt sTs (bvudiv N #x0000000000000000000000000000000000000000000000000000000000000002)))))
(define-fun inRange ((x Word)) Bool (and (bvuge x #x0000000000000000000000000000000000000000000000000000000000000001) (bvult x N)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= rZig rTs)
    (= sZig sTs)
    (= (validateSignature rZig sZig true) tsValidRS)
    (= (validateSignature rZig sZig false) (and (inRange rZig) (inRange sZig)))
    (= (bvlshr N #x0000000000000000000000000000000000000000000000000000000000000001) (bvudiv N #x0000000000000000000000000000000000000000000000000000000000000002))
    (= (bvlshr N #x0000000000000000000000000000000000000000000000000000000000000001) #x7fffffffffffffffffffffffffffffff5d576e7357a4501ddfe92f46681b20a0))))
(check-sat)
(exit)
