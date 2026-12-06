;; ==========================================================================
;; Theorem : ts_signature_normalize_sub_equiv
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL 32-byte s: TS Signature.normalize's byte-wise borrow subtraction
;;   (diff = order[i] - s[i] - borrow; out[i] = diff & 0xff; borrow = diff < 0) computes
;;   exactly the 256-bit n - s for both curve-order tables, which equal the real secp256k1
;;   and P-256 orders, and the final borrow is set iff s > n. Hence for every in-range
;;   high-s value (n >> 1 < s < n) the result is in [1, n >> 1]: canonical and nonzero.
;; Notes   :
;;   JS `diff & 0xff` takes the low 8 bits of the int32 two's complement of diff in
;;   [-256, 255]; the 16-bit two's-complement model has the same low byte.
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
(define-fun sWord () Word (concat s0 s1 s2 s3 s4 s5 s6 s7 s8 s9 s10 s11 s12 s13 s14 s15 s16 s17 s18 s19 s20 s21 s22 s23 s24 s25 s26 s27 s28 s29 s30 s31))
(define-fun orderK1 () Word (concat #xff #xff #xff #xff #xff #xff #xff #xff #xff #xff #xff #xff #xff #xff #xff #xfe #xba #xae #xdc #xe6 #xaf #x48 #xa0 #x3b #xbf #xd2 #x5e #x8c #xd0 #x36 #x41 #x41))
(define-fun dK131 () (_ BitVec 16) (bvsub (bvsub #x0041 ((_ zero_extend 8) s31)) #x0000))
(define-fun dK130 () (_ BitVec 16) (bvsub (bvsub #x0041 ((_ zero_extend 8) s30)) (ite (bvslt dK131 #x0000) #x0001 #x0000)))
(define-fun dK129 () (_ BitVec 16) (bvsub (bvsub #x0036 ((_ zero_extend 8) s29)) (ite (bvslt dK130 #x0000) #x0001 #x0000)))
(define-fun dK128 () (_ BitVec 16) (bvsub (bvsub #x00d0 ((_ zero_extend 8) s28)) (ite (bvslt dK129 #x0000) #x0001 #x0000)))
(define-fun dK127 () (_ BitVec 16) (bvsub (bvsub #x008c ((_ zero_extend 8) s27)) (ite (bvslt dK128 #x0000) #x0001 #x0000)))
(define-fun dK126 () (_ BitVec 16) (bvsub (bvsub #x005e ((_ zero_extend 8) s26)) (ite (bvslt dK127 #x0000) #x0001 #x0000)))
(define-fun dK125 () (_ BitVec 16) (bvsub (bvsub #x00d2 ((_ zero_extend 8) s25)) (ite (bvslt dK126 #x0000) #x0001 #x0000)))
(define-fun dK124 () (_ BitVec 16) (bvsub (bvsub #x00bf ((_ zero_extend 8) s24)) (ite (bvslt dK125 #x0000) #x0001 #x0000)))
(define-fun dK123 () (_ BitVec 16) (bvsub (bvsub #x003b ((_ zero_extend 8) s23)) (ite (bvslt dK124 #x0000) #x0001 #x0000)))
(define-fun dK122 () (_ BitVec 16) (bvsub (bvsub #x00a0 ((_ zero_extend 8) s22)) (ite (bvslt dK123 #x0000) #x0001 #x0000)))
(define-fun dK121 () (_ BitVec 16) (bvsub (bvsub #x0048 ((_ zero_extend 8) s21)) (ite (bvslt dK122 #x0000) #x0001 #x0000)))
(define-fun dK120 () (_ BitVec 16) (bvsub (bvsub #x00af ((_ zero_extend 8) s20)) (ite (bvslt dK121 #x0000) #x0001 #x0000)))
(define-fun dK119 () (_ BitVec 16) (bvsub (bvsub #x00e6 ((_ zero_extend 8) s19)) (ite (bvslt dK120 #x0000) #x0001 #x0000)))
(define-fun dK118 () (_ BitVec 16) (bvsub (bvsub #x00dc ((_ zero_extend 8) s18)) (ite (bvslt dK119 #x0000) #x0001 #x0000)))
(define-fun dK117 () (_ BitVec 16) (bvsub (bvsub #x00ae ((_ zero_extend 8) s17)) (ite (bvslt dK118 #x0000) #x0001 #x0000)))
(define-fun dK116 () (_ BitVec 16) (bvsub (bvsub #x00ba ((_ zero_extend 8) s16)) (ite (bvslt dK117 #x0000) #x0001 #x0000)))
(define-fun dK115 () (_ BitVec 16) (bvsub (bvsub #x00fe ((_ zero_extend 8) s15)) (ite (bvslt dK116 #x0000) #x0001 #x0000)))
(define-fun dK114 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s14)) (ite (bvslt dK115 #x0000) #x0001 #x0000)))
(define-fun dK113 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s13)) (ite (bvslt dK114 #x0000) #x0001 #x0000)))
(define-fun dK112 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s12)) (ite (bvslt dK113 #x0000) #x0001 #x0000)))
(define-fun dK111 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s11)) (ite (bvslt dK112 #x0000) #x0001 #x0000)))
(define-fun dK110 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s10)) (ite (bvslt dK111 #x0000) #x0001 #x0000)))
(define-fun dK19 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s9)) (ite (bvslt dK110 #x0000) #x0001 #x0000)))
(define-fun dK18 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s8)) (ite (bvslt dK19 #x0000) #x0001 #x0000)))
(define-fun dK17 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s7)) (ite (bvslt dK18 #x0000) #x0001 #x0000)))
(define-fun dK16 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s6)) (ite (bvslt dK17 #x0000) #x0001 #x0000)))
(define-fun dK15 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s5)) (ite (bvslt dK16 #x0000) #x0001 #x0000)))
(define-fun dK14 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s4)) (ite (bvslt dK15 #x0000) #x0001 #x0000)))
(define-fun dK13 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s3)) (ite (bvslt dK14 #x0000) #x0001 #x0000)))
(define-fun dK12 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s2)) (ite (bvslt dK13 #x0000) #x0001 #x0000)))
(define-fun dK11 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s1)) (ite (bvslt dK12 #x0000) #x0001 #x0000)))
(define-fun dK10 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s0)) (ite (bvslt dK11 #x0000) #x0001 #x0000)))
(define-fun outK1 () Word (concat ((_ extract 7 0) dK10) ((_ extract 7 0) dK11) ((_ extract 7 0) dK12) ((_ extract 7 0) dK13) ((_ extract 7 0) dK14) ((_ extract 7 0) dK15) ((_ extract 7 0) dK16) ((_ extract 7 0) dK17) ((_ extract 7 0) dK18) ((_ extract 7 0) dK19) ((_ extract 7 0) dK110) ((_ extract 7 0) dK111) ((_ extract 7 0) dK112) ((_ extract 7 0) dK113) ((_ extract 7 0) dK114) ((_ extract 7 0) dK115) ((_ extract 7 0) dK116) ((_ extract 7 0) dK117) ((_ extract 7 0) dK118) ((_ extract 7 0) dK119) ((_ extract 7 0) dK120) ((_ extract 7 0) dK121) ((_ extract 7 0) dK122) ((_ extract 7 0) dK123) ((_ extract 7 0) dK124) ((_ extract 7 0) dK125) ((_ extract 7 0) dK126) ((_ extract 7 0) dK127) ((_ extract 7 0) dK128) ((_ extract 7 0) dK129) ((_ extract 7 0) dK130) ((_ extract 7 0) dK131)))
(define-fun borrowOutK1 () Bool (= (ite (bvslt dK10 #x0000) #x0001 #x0000) #x0001))
(define-fun orderP () Word (concat #xff #xff #xff #xff #x00 #x00 #x00 #x00 #xff #xff #xff #xff #xff #xff #xff #xff #xbc #xe6 #xfa #xad #xa7 #x17 #x9e #x84 #xf3 #xb9 #xca #xc2 #xfc #x63 #x25 #x51))
(define-fun dP31 () (_ BitVec 16) (bvsub (bvsub #x0051 ((_ zero_extend 8) s31)) #x0000))
(define-fun dP30 () (_ BitVec 16) (bvsub (bvsub #x0025 ((_ zero_extend 8) s30)) (ite (bvslt dP31 #x0000) #x0001 #x0000)))
(define-fun dP29 () (_ BitVec 16) (bvsub (bvsub #x0063 ((_ zero_extend 8) s29)) (ite (bvslt dP30 #x0000) #x0001 #x0000)))
(define-fun dP28 () (_ BitVec 16) (bvsub (bvsub #x00fc ((_ zero_extend 8) s28)) (ite (bvslt dP29 #x0000) #x0001 #x0000)))
(define-fun dP27 () (_ BitVec 16) (bvsub (bvsub #x00c2 ((_ zero_extend 8) s27)) (ite (bvslt dP28 #x0000) #x0001 #x0000)))
(define-fun dP26 () (_ BitVec 16) (bvsub (bvsub #x00ca ((_ zero_extend 8) s26)) (ite (bvslt dP27 #x0000) #x0001 #x0000)))
(define-fun dP25 () (_ BitVec 16) (bvsub (bvsub #x00b9 ((_ zero_extend 8) s25)) (ite (bvslt dP26 #x0000) #x0001 #x0000)))
(define-fun dP24 () (_ BitVec 16) (bvsub (bvsub #x00f3 ((_ zero_extend 8) s24)) (ite (bvslt dP25 #x0000) #x0001 #x0000)))
(define-fun dP23 () (_ BitVec 16) (bvsub (bvsub #x0084 ((_ zero_extend 8) s23)) (ite (bvslt dP24 #x0000) #x0001 #x0000)))
(define-fun dP22 () (_ BitVec 16) (bvsub (bvsub #x009e ((_ zero_extend 8) s22)) (ite (bvslt dP23 #x0000) #x0001 #x0000)))
(define-fun dP21 () (_ BitVec 16) (bvsub (bvsub #x0017 ((_ zero_extend 8) s21)) (ite (bvslt dP22 #x0000) #x0001 #x0000)))
(define-fun dP20 () (_ BitVec 16) (bvsub (bvsub #x00a7 ((_ zero_extend 8) s20)) (ite (bvslt dP21 #x0000) #x0001 #x0000)))
(define-fun dP19 () (_ BitVec 16) (bvsub (bvsub #x00ad ((_ zero_extend 8) s19)) (ite (bvslt dP20 #x0000) #x0001 #x0000)))
(define-fun dP18 () (_ BitVec 16) (bvsub (bvsub #x00fa ((_ zero_extend 8) s18)) (ite (bvslt dP19 #x0000) #x0001 #x0000)))
(define-fun dP17 () (_ BitVec 16) (bvsub (bvsub #x00e6 ((_ zero_extend 8) s17)) (ite (bvslt dP18 #x0000) #x0001 #x0000)))
(define-fun dP16 () (_ BitVec 16) (bvsub (bvsub #x00bc ((_ zero_extend 8) s16)) (ite (bvslt dP17 #x0000) #x0001 #x0000)))
(define-fun dP15 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s15)) (ite (bvslt dP16 #x0000) #x0001 #x0000)))
(define-fun dP14 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s14)) (ite (bvslt dP15 #x0000) #x0001 #x0000)))
(define-fun dP13 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s13)) (ite (bvslt dP14 #x0000) #x0001 #x0000)))
(define-fun dP12 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s12)) (ite (bvslt dP13 #x0000) #x0001 #x0000)))
(define-fun dP11 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s11)) (ite (bvslt dP12 #x0000) #x0001 #x0000)))
(define-fun dP10 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s10)) (ite (bvslt dP11 #x0000) #x0001 #x0000)))
(define-fun dP9 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s9)) (ite (bvslt dP10 #x0000) #x0001 #x0000)))
(define-fun dP8 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s8)) (ite (bvslt dP9 #x0000) #x0001 #x0000)))
(define-fun dP7 () (_ BitVec 16) (bvsub (bvsub #x0000 ((_ zero_extend 8) s7)) (ite (bvslt dP8 #x0000) #x0001 #x0000)))
(define-fun dP6 () (_ BitVec 16) (bvsub (bvsub #x0000 ((_ zero_extend 8) s6)) (ite (bvslt dP7 #x0000) #x0001 #x0000)))
(define-fun dP5 () (_ BitVec 16) (bvsub (bvsub #x0000 ((_ zero_extend 8) s5)) (ite (bvslt dP6 #x0000) #x0001 #x0000)))
(define-fun dP4 () (_ BitVec 16) (bvsub (bvsub #x0000 ((_ zero_extend 8) s4)) (ite (bvslt dP5 #x0000) #x0001 #x0000)))
(define-fun dP3 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s3)) (ite (bvslt dP4 #x0000) #x0001 #x0000)))
(define-fun dP2 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s2)) (ite (bvslt dP3 #x0000) #x0001 #x0000)))
(define-fun dP1 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s1)) (ite (bvslt dP2 #x0000) #x0001 #x0000)))
(define-fun dP0 () (_ BitVec 16) (bvsub (bvsub #x00ff ((_ zero_extend 8) s0)) (ite (bvslt dP1 #x0000) #x0001 #x0000)))
(define-fun outP () Word (concat ((_ extract 7 0) dP0) ((_ extract 7 0) dP1) ((_ extract 7 0) dP2) ((_ extract 7 0) dP3) ((_ extract 7 0) dP4) ((_ extract 7 0) dP5) ((_ extract 7 0) dP6) ((_ extract 7 0) dP7) ((_ extract 7 0) dP8) ((_ extract 7 0) dP9) ((_ extract 7 0) dP10) ((_ extract 7 0) dP11) ((_ extract 7 0) dP12) ((_ extract 7 0) dP13) ((_ extract 7 0) dP14) ((_ extract 7 0) dP15) ((_ extract 7 0) dP16) ((_ extract 7 0) dP17) ((_ extract 7 0) dP18) ((_ extract 7 0) dP19) ((_ extract 7 0) dP20) ((_ extract 7 0) dP21) ((_ extract 7 0) dP22) ((_ extract 7 0) dP23) ((_ extract 7 0) dP24) ((_ extract 7 0) dP25) ((_ extract 7 0) dP26) ((_ extract 7 0) dP27) ((_ extract 7 0) dP28) ((_ extract 7 0) dP29) ((_ extract 7 0) dP30) ((_ extract 7 0) dP31)))
(define-fun borrowOutP () Bool (= (ite (bvslt dP0 #x0000) #x0001 #x0000) #x0001))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (= orderK1 #xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141)
    (= orderP #xffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551)
    (= outK1 (bvsub orderK1 sWord))
    (= outP (bvsub orderP sWord))
    (= borrowOutK1 (bvugt sWord orderK1))
    (= borrowOutP (bvugt sWord orderP))
    (=> (and (bvult (bvlshr orderK1 #x0000000000000000000000000000000000000000000000000000000000000001) sWord) (bvult sWord orderK1)) (and (bvuge outK1 #x0000000000000000000000000000000000000000000000000000000000000001) (bvule outK1 (bvlshr orderK1 #x0000000000000000000000000000000000000000000000000000000000000001))))
    (=> (and (bvult (bvlshr orderP #x0000000000000000000000000000000000000000000000000000000000000001) sWord) (bvult sWord orderP)) (and (bvuge outP #x0000000000000000000000000000000000000000000000000000000000000001) (bvule outP (bvlshr orderP #x0000000000000000000000000000000000000000000000000000000000000001)))))))
(check-sat)
(exit)
