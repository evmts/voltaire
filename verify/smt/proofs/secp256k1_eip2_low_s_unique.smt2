;; ==========================================================================
;; Theorem : secp256k1_eip2_low_s_unique
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL s that recoverPubkeyAllowHighS accepts (1 <= s <= n - 1) with the real
;;   secp256k1 group order n (odd): t = n - s is also in [1, n - 1], EXACTLY ONE of s and t
;;   is <= n >> 1 (the EIP-2 bound recoverPubkey enforces), s != t, and n - t = s, so
;;   s -> n - s is an involution that maps every high-s signature to the unique low-s one.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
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
;; --- [zig] packages/voltaire-zig/src/crypto/secp256k1.zig:176 (recoverPubkey)
;;   | pub fn recoverPubkey(
;;   |     hash: []const u8,
;;   |     r: []const u8,
;;   |     s: []const u8,
;;   |     v: u8,
;;   | ) ![64]u8 {
;;   |     return recoverPubkeyWithOptions(hash, r, s, v, true);
;;   | }
;; --- [zig] packages/voltaire-zig/src/crypto/secp256k1.zig:187 (recoverPubkeyAllowHighS)
;;   | pub fn recoverPubkeyAllowHighS(
;;   |     hash: []const u8,
;;   |     r: []const u8,
;;   |     s: []const u8,
;;   |     v: u8,
;;   | ) ![64]u8 {
;;   |     return recoverPubkeyWithOptions(hash, r, s, v, false);
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const s Word)
(define-fun N () Word #xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141)
(define-fun half () Word (bvlshr N #x0000000000000000000000000000000000000000000000000000000000000001))
(define-fun t () Word (bvsub N s))

;; ---- Hypotheses
; validateSignature range check: 1 <= s and s < n
(assert (and (bvuge s #x0000000000000000000000000000000000000000000000000000000000000001) (bvult s N)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (and (bvuge t #x0000000000000000000000000000000000000000000000000000000000000001) (bvult t N))
    (xor (bvule s half) (bvule t half))
    (not (= s t))
    (= (bvsub N t) s))))
(check-sat)
(exit)
