;; ==========================================================================
;; Theorem : ts_signature_normalize_v_flip
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL non-negative safe-integer v (v <= 2^53 - 1), TS Signature.normalize's v update
;;   flips the y-parity and keeps everything else:
;;     yParity form v in {0, 1}:      v' = 1 - v;
;;     legacy v in {27, 28}:          v' = 55 - v;
;;     EIP-155 v = 2*chainId + 35 + p: v' = 2*chainId + 35 + (1 - p) (same chain id);
;;     any other v:                   unchanged;
;;   and v' <= 2^53, so the new value is an exactly representable JS number.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [ts] packages/voltaire-ts/src/primitives/Signature/normalize.js:19 (normalize)
;;   | export function normalize(signature) {
;;   | 	// Ed25519 signatures are always canonical
;;   | 	if (signature.algorithm === "ed25519") {
;;   | 		return signature;
;;   | 	}
;;   | 
;;   | 	// If already canonical, return as-is
;;   | 	if (isCanonical(signature)) {
;;   | 		return signature;
;;   | 	}
;;   | 
;;   | 	// Extract r and s
;;   | 	const r = signature.slice(0, COMPONENT_SIZE);
;;   | 	const s = signature.slice(COMPONENT_SIZE, COMPONENT_SIZE * 2);
;;   | 
;;   | 	// Get curve order
;;   | 	const curveOrder =
;;   | 		signature.algorithm === "secp256k1"
;;   | 			? // secp256k1 curve order
;;   | 				new Uint8Array([
;;   | 					0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
;;   | 					0xff, 0xff, 0xff, 0xff, 0xfe, 0xba, 0xae, 0xdc, 0xe6, 0xaf, 0x48,
;;   | 					0xa0, 0x3b, 0xbf, 0xd2, 0x5e, 0x8c, 0xd0, 0x36, 0x41, 0x41,
;;   | 				])
;;   | 			: // P-256 curve order
;;   | 				new Uint8Array([
;;   | 					0xff, 0xff, 0xff, 0xff, 0x00, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff,
;;   | 					0xff, 0xff, 0xff, 0xff, 0xff, 0xbc, 0xe6, 0xfa, 0xad, 0xa7, 0x17,
;;   | 					0x9e, 0x84, 0xf3, 0xb9, 0xca, 0xc2, 0xfc, 0x63, 0x25, 0x51,
;;   | 				]);
;;   | 
;;   | 	// Calculate s_normalized = n - s
;;   | 	const sNormalized = new Uint8Array(COMPONENT_SIZE);
;;   | 	let borrow = 0;
;;   | 
;;   | 	for (let i = COMPONENT_SIZE - 1; i >= 0; i--) {
;;   | 		const diff = (curveOrder[i] ?? 0) - (s[i] ?? 0) - borrow;
;;   | 		sNormalized[i] = diff & 0xff;
;;   | 		borrow = diff < 0 ? 1 : 0;
;;   | 	}
;;   | 
;;   | 	// Return new signature with normalized s
;;   | 	if (signature.algorithm === "secp256k1") {
;;   | 		// Flip v if present
;;   | 		// For yParity (v = 0 or 1): flip between 0 and 1
;;   | 		// For legacy (v = 27 or 28): flip between 27 and 28
;;   | 		// For EIP-155 (v >= 35): v = chainId * 2 + 35 + yParity, flip parity with ±1
;;   | 		// yParity is encoded in the least significant bit relative to the base (chainId * 2 + 35)
;;   | 		// Since base is always odd, flipping yParity means: odd v -> even v (+1), even v -> odd v (-1)
;;   | 		let v = signature.v;
;;   | 		if (v !== undefined) {
;;   | 			if (v === 0 || v === 1) {
;;   | 				v = 1 - v;
;;   | 			} else if (v === 27 || v === 28) {
;;   | 				v = v === 27 ? 28 : 27;
;;   | 			} else if (v >= 35) {
;;   | 				// EIP-155: flip parity - odd becomes even (+1), even becomes odd (-1)
;;   | 				v = v % 2 === 0 ? v - 1 : v + 1;
;;   | 			}
;;   | 		}
;;   | 		return fromSecp256k1(Hash.from(r), Hash.from(sNormalized), v);
;;   | 	}
;;   | 
;;   | 	return fromP256(Hash.from(r), Hash.from(sNormalized));
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const v (_ BitVec 64))
; if (v === 0 || v === 1) v = 1 - v
; else if (v === 27 || v === 28) v = v === 27 ? 28 : 27
; else if (v >= 35) v = v % 2 === 0 ? v - 1 : v + 1
(define-fun vNew () (_ BitVec 64)
  (ite (or (= v #x0000000000000000) (= v #x0000000000000001)) (bvsub #x0000000000000001 v)
  (ite (or (= v #x000000000000001b) (= v #x000000000000001c)) (ite (= v #x000000000000001b) #x000000000000001c #x000000000000001b)
  (ite (bvuge v #x0000000000000023)
       (ite (= (bvurem v #x0000000000000002) #x0000000000000000) (bvsub v #x0000000000000001) (bvadd v #x0000000000000001))
       v))))
(define-fun eip155 ((x (_ BitVec 64))) Bool (bvuge x #x0000000000000023))
(define-fun chainId ((x (_ BitVec 64))) (_ BitVec 64) (bvudiv (bvsub x #x0000000000000023) #x0000000000000002))
(define-fun parity ((x (_ BitVec 64))) (_ BitVec 64) (bvurem (bvsub x #x0000000000000023) #x0000000000000002))

;; ---- Hypotheses
; v is a non-negative safe integer
(assert (bvule v #x001fffffffffffff))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (=> (bvule v #x0000000000000001) (= vNew (bvsub #x0000000000000001 v)))
    (=> (or (= v #x000000000000001b) (= v #x000000000000001c)) (= vNew (bvsub #x0000000000000037 v)))
    (=> (eip155 v) (and (eip155 vNew) (= (chainId vNew) (chainId v)) (= (parity vNew) (bvsub #x0000000000000001 (parity v)))))
    (=> (and (bvuge v #x0000000000000002) (bvule v #x0000000000000022) (not (= v #x000000000000001b)) (not (= v #x000000000000001c))) (= vNew v))
    (bvule vNew #x0020000000000000))))
(check-sat)
(exit)
