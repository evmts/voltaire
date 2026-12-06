;; ==========================================================================
;; Theorem : secp256k1_recovery_id_mapping
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL u8 v: recoverPubkeyWithOptions accepts v exactly when TS isValidSignature's
;;   v check accepts it (v in {0, 1, 27, 28}); for every accepted v the recovery id is in
;;   {0, 1} (27 -> 0 and 28 -> 1, the same ids as 0 and 1, so the legacy and yParity forms of
;;   one signature recover the same key).
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/crypto/secp256k1.zig:196 (recoverPubkeyWithOptions)
;;   | fn recoverPubkeyWithOptions(
;;   |     hash: []const u8,
;;   |     r: []const u8,
;;   |     s: []const u8,
;;   |     v: u8,
;;   |     enforce_low_s: bool,
;;   | ) ![64]u8 {
;;   |     if (hash.len != 32) return error.InvalidHashLength;
;;   |     if (r.len != 32) return error.InvalidRLength;
;;   |     if (s.len != 32) return error.InvalidSLength;
;;   | 
;;   |     // Parse r and s as u256 (big-endian)
;;   |     const r_u256 = std.mem.readInt(u256, r[0..32], .big);
;;   |     const s_u256 = std.mem.readInt(u256, s[0..32], .big);
;;   | 
;;   |     // v in Ethereum is 27 or 28, we need recoveryId 0 or 1
;;   |     var recoveryId: u8 = undefined;
;;   |     if (v >= 27 and v <= 28) {
;;   |         recoveryId = v - 27;
;;   |     } else if (v <= 1) {
;;   |         recoveryId = v;
;;   |     } else {
;;   |         return error.InvalidRecoveryId;
;;   |     }
;;   | 
;;   |     if (!validateSignature(r_u256, s_u256, enforce_low_s)) return error.InvalidSignature;
;;   | 
;;   |     // Use internal recovery
;;   |     var hash_array: [32]u8 = undefined;
;;   |     @memcpy(&hash_array, hash);
;;   | 
;;   |     const Q = recoverPublicKeyPoint(hash_array, r_u256, s_u256, recoveryId) catch return error.InvalidSignature;
;;   | 
;;   |     // Return public key as 64 bytes (x || y)
;;   |     var pub_key: [64]u8 = undefined;
;;   |     std.mem.writeInt(u256, pub_key[0..32], Q.x, .big);
;;   |     std.mem.writeInt(u256, pub_key[32..64], Q.y, .big);
;;   | 
;;   |     return pub_key;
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

(declare-const v (_ BitVec 8))
; if (v >= 27 and v <= 28) recoveryId = v - 27 else if (v <= 1) recoveryId = v else error
(define-fun legacy () Bool (and (bvuge v #x1b) (bvule v #x1c)))
(define-fun zigAccepts () Bool (or legacy (bvule v #x01)))
(define-fun recoveryId () (_ BitVec 8) (ite legacy (bvsub v #x1b) v))
; isValidSignature.js: v !== 0 && v !== 1 && v !== 27 && v !== 28 -> false
(define-fun tsAccepts () Bool (or (= v #x00) (= v #x01) (= v #x1b) (= v #x1c)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= zigAccepts tsAccepts)
    (=> zigAccepts (bvule recoveryId #x01))
    (=> zigAccepts (= recoveryId (ite legacy (bvxor (bvand v #x01) #x01) v))))))
(check-sat)
(exit)
