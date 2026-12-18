;; ==========================================================================
;; Theorem : js_double_rlp_length_guard_exact
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL length-of-length values k in [1, 8], accumulated JS lengths c (any binary64
;;   value rounded from an integer < 2^64, see js_double_length_accum_exact_or_huge) and
;;   typed-array lengths L <= 2^53 - 1: TS RLP isCanonical's `bytes.length < 1 + lengthOfLength
;;   + length` and `length < 56` decide exactly as the integer comparisons on c's value.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [ts] packages/voltaire-ts/src/primitives/Rlp/isCanonical.js:34 (isCanonical)
;;   | export function isCanonical(bytes, depth = 0) {
;;   | 	if (bytes.length === 0) {
;;   | 		return false;
;;   | 	}
;;   | 
;;   | 	// Prevent infinite recursion (MAX_DEPTH is 32)
;;   | 	// Allow up to depth 31 (0-indexed, so 32 total levels)
;;   | 	if (depth > 31) {
;;   | 		return false;
;;   | 	}
;;   | 
;;   | 	const prefix = bytes[0];
;;   | 	if (prefix === undefined) {
;;   | 		return false;
;;   | 	}
;;   | 
;;   | 	// Single byte [0x00, 0x7f]
;;   | 	if (prefix <= 0x7f) {
;;   | 		return depth === 0 ? bytes.length === 1 : true;
;;   | 	}
;;   | 
;;   | 	// Short string [0x80, 0xb7]
;;   | 	if (prefix <= 0xb7) {
;;   | 		const length = prefix - 0x80;
;;   | 
;;   | 		// Non-canonical: single byte < 0x80 should not be prefixed
;;   | 		if (length === 1 && bytes.length > 1) {
;;   | 			const nextByte = bytes[1];
;;   | 			if (nextByte !== undefined && nextByte < 0x80) {
;;   | 				return false;
;;   | 			}
;;   | 		}
;;   | 
;;   | 		if (bytes.length < 1 + length) {
;;   | 			return false;
;;   | 		}
;;   | 		if (depth === 0 && bytes.length !== 1 + length) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		return true;
;;   | 	}
;;   | 
;;   | 	// Long string [0xb8, 0xbf]
;;   | 	if (prefix <= 0xbf) {
;;   | 		const lengthOfLength = prefix - 0xb7;
;;   | 		if (bytes.length < 1 + lengthOfLength) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		// Non-canonical: leading zeros in length
;;   | 		if (bytes[1] === 0) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		let length = 0;
;;   | 		for (let i = 0; i < lengthOfLength; i++) {
;;   | 			const byte = bytes[1 + i];
;;   | 			if (byte === undefined) {
;;   | 				return false;
;;   | 			}
;;   | 			length = length * 256 + byte;
;;   | 		}
;;   | 
;;   | 		// Non-canonical: < 56 bytes should use short form
;;   | 		if (length < 56) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		if (bytes.length < 1 + lengthOfLength + length) {
;;   | 			return false;
;;   | 		}
;;   | 		if (depth === 0 && bytes.length !== 1 + lengthOfLength + length) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		return true;
;;   | 	}
;;   | 
;;   | 	// Short list [0xc0, 0xf7]
;;   | 	if (prefix <= 0xf7) {
;;   | 		const length = prefix - 0xc0;
;;   | 		if (bytes.length < 1 + length) {
;;   | 			return false;
;;   | 		}
;;   | 		if (depth === 0 && bytes.length !== 1 + length) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		// Recursively validate list items using zero-copy subarray
;;   | 		let offset = 1;
;;   | 		while (offset < 1 + length) {
;;   | 			const tail = bytes.subarray(offset, 1 + length);
;;   | 			if (!isCanonical(tail, depth + 1)) {
;;   | 				return false;
;;   | 			}
;;   | 			// Calculate item length to advance offset
;;   | 			const itemLength = getItemLength(tail);
;;   | 			if (itemLength === 0) {
;;   | 				return false;
;;   | 			}
;;   | 			offset += itemLength;
;;   | 		}
;;   | 
;;   | 		return offset === 1 + length;
;;   | 	}
;;   | 
;;   | 	// Long list [0xf8, 0xff]
;;   | 	if (prefix <= 0xff) {
;;   | 		const lengthOfLength = prefix - 0xf7;
;;   | 		if (bytes.length < 1 + lengthOfLength) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		// Non-canonical: leading zeros in length
;;   | 		if (bytes[1] === 0) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		let length = 0;
;;   | 		for (let i = 0; i < lengthOfLength; i++) {
;;   | 			const byte = bytes[1 + i];
;;   | 			if (byte === undefined) {
;;   | 				return false;
;;   | 			}
;;   | 			length = length * 256 + byte;
;;   | 		}
;;   | 
;;   | 		// Non-canonical: < 56 bytes should use short form
;;   | 		if (length < 56) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		if (bytes.length < 1 + lengthOfLength + length) {
;;   | 			return false;
;;   | 		}
;;   | 		if (depth === 0 && bytes.length !== 1 + lengthOfLength + length) {
;;   | 			return false;
;;   | 		}
;;   | 
;;   | 		// Recursively validate list items using zero-copy subarray
;;   | 		let offset = 1 + lengthOfLength;
;;   | 		const endOffset = 1 + lengthOfLength + length;
;;   | 		while (offset < endOffset) {
;;   | 			const tail = bytes.subarray(offset, endOffset);
;;   | 			if (!isCanonical(tail, depth + 1)) {
;;   | 				return false;
;;   | 			}
;;   | 			// Calculate item length to advance offset
;;   | 			const itemLength = getItemLength(tail);
;;   | 			if (itemLength === 0) {
;;   | 				return false;
;;   | 			}
;;   | 			offset += itemLength;
;;   | 		}
;;   | 
;;   | 		return offset === endOffset;
;;   | 	}
;;   | 
;;   | 	return false;
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_FPBV)
(define-sort Word () (_ BitVec 256))

(declare-const k (_ BitVec 64))
(declare-const raw (_ BitVec 64))
(declare-const lb (_ BitVec 64))
(define-fun fpZero () Float64 (_ +zero 11 53))
(define-fun isNatural ((x Float64)) Bool
  (and (not (fp.isNaN x)) (not (fp.isInfinite x)) (fp.leq fpZero x) (fp.eq (fp.roundToIntegral RTZ x) x)))
(define-fun fromU ((x (_ BitVec 64))) Float64 ((_ to_fp_unsigned 11 53) RNE x))
(define-fun c () Float64 (fromU raw))
(define-fun cNat () (_ BitVec 72) ((_ fp.to_ubv 72) RTZ c))
(define-fun jsShort () Bool (fp.lt (fromU lb) (fp.add RNE (fp.add RNE (fromU #x0000000000000001) (fromU k)) c)))
(define-fun exactShort () Bool (bvult ((_ zero_extend 8) lb) (bvadd (bvadd #x000000000000000001 ((_ zero_extend 8) k)) cNat)))

;; ---- Hypotheses
; k = prefix - 0xb7 or prefix - 0xf7 in [1, 8]
(assert (and (bvuge k #x0000000000000001) (bvule k #x0000000000000008)))
; bytes.length is a typed-array length
(assert (bvule lb #x001fffffffffffff))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and (= jsShort exactShort) (= (fp.lt c (fromU #x0000000000000038)) (bvult cNat #x000000000000000038)))))
(check-sat)
(exit)
