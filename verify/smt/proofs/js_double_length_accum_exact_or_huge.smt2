;; ==========================================================================
;; Theorem : js_double_length_accum_exact_or_huge
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL non-negative integer JS numbers x and bytes b, one step of the TS long-length
;;   accumulation `length = length * 256 + byte` (RLP isCanonical / getItemLength /
;;   readLongLength, IEEE-754 round-to-nearest-even) is
;;     exact when x < 2^45 (so the result is < 2^53), and
;;     >= 2^53 when x >= 2^45.
;;   By induction over the <= 8 length bytes the JS value equals the exact value whenever
;;   that is < 2^53, and is otherwise >= 2^53, larger than any typed-array length, so every
;;   `< 56` and `bytes.length < ...` comparison decides as with exact integers.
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
;; --- [ts] packages/voltaire-ts/src/primitives/Rlp/isCanonical.js:203 (getItemLength)
;;   | function getItemLength(bytes) {
;;   | 	if (bytes.length === 0) {
;;   | 		return 0;
;;   | 	}
;;   | 
;;   | 	const prefix = bytes[0];
;;   | 	if (prefix === undefined) {
;;   | 		return 0;
;;   | 	}
;;   | 
;;   | 	// Single byte [0x00, 0x7f]
;;   | 	if (prefix <= 0x7f) {
;;   | 		return 1;
;;   | 	}
;;   | 
;;   | 	// Short string [0x80, 0xb7]
;;   | 	if (prefix <= 0xb7) {
;;   | 		const length = prefix - 0x80;
;;   | 		if (bytes.length < 1 + length) {
;;   | 			return 0;
;;   | 		}
;;   | 		return 1 + length;
;;   | 	}
;;   | 
;;   | 	// Long string [0xb8, 0xbf]
;;   | 	if (prefix <= 0xbf) {
;;   | 		const lengthOfLength = prefix - 0xb7;
;;   | 		if (bytes.length < 1 + lengthOfLength) {
;;   | 			return 0;
;;   | 		}
;;   | 
;;   | 		let length = 0;
;;   | 		for (let i = 0; i < lengthOfLength; i++) {
;;   | 			const byte = bytes[1 + i];
;;   | 			if (byte === undefined) {
;;   | 				return 0;
;;   | 			}
;;   | 			length = length * 256 + byte;
;;   | 		}
;;   | 
;;   | 		if (bytes.length < 1 + lengthOfLength + length) {
;;   | 			return 0;
;;   | 		}
;;   | 		return 1 + lengthOfLength + length;
;;   | 	}
;;   | 
;;   | 	// Short list [0xc0, 0xf7]
;;   | 	if (prefix <= 0xf7) {
;;   | 		const length = prefix - 0xc0;
;;   | 		if (bytes.length < 1 + length) {
;;   | 			return 0;
;;   | 		}
;;   | 		return 1 + length;
;;   | 	}
;;   | 
;;   | 	// Long list [0xf8, 0xff]
;;   | 	const lengthOfLength = prefix - 0xf7;
;;   | 	if (bytes.length < 1 + lengthOfLength) {
;;   | 		return 0;
;;   | 	}
;;   | 
;;   | 	let length = 0;
;;   | 	for (let i = 0; i < lengthOfLength; i++) {
;;   | 		const byte = bytes[1 + i];
;;   | 		if (byte === undefined) {
;;   | 			return 0;
;;   | 		}
;;   | 		length = length * 256 + byte;
;;   | 	}
;;   | 
;;   | 	if (bytes.length < 1 + lengthOfLength + length) {
;;   | 		return 0;
;;   | 	}
;;   | 	return 1 + lengthOfLength + length;
;;   | }
;; --- [ts] packages/voltaire-ts/src/primitives/Rlp/getRlpItemLength.js:15 (readLongLength)
;;   | function readLongLength(bytes, offset, end, lengthOfLength, kind) {
;;   | 	const available = end - offset;
;;   | 	if (available < 1 + lengthOfLength) {
;;   | 		throw new RlpDecodingError(
;;   | 			`Expected ${1 + lengthOfLength} bytes for length, got ${available}`,
;;   | 			{
;;   | 				code: "RLP_INPUT_TOO_SHORT",
;;   | 				context: { expected: 1 + lengthOfLength, actual: available, offset },
;;   | 			},
;;   | 		);
;;   | 	}
;;   | 
;;   | 	if (bytes[offset + 1] === 0) {
;;   | 		throw new RlpDecodingError("Length encoding has leading zeros", {
;;   | 			code: "RLP_LEADING_ZEROS",
;;   | 			context: { prefix: bytes[offset], offset },
;;   | 		});
;;   | 	}
;;   | 
;;   | 	let length = 0;
;;   | 	for (let i = 0; i < lengthOfLength; i++) {
;;   | 		length = length * 256 + /** @type {number} */ (bytes[offset + 1 + i]);
;;   | 	}
;;   | 
;;   | 	if (length < 56) {
;;   | 		throw new RlpDecodingError(`${kind} < 56 bytes should use short form`, {
;;   | 			code: "RLP_NON_CANONICAL_SIZE",
;;   | 			context: { length, prefix: bytes[offset], offset },
;;   | 		});
;;   | 	}
;;   | 	return length;
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_FPBV)
(define-sort Word () (_ BitVec 256))

(declare-const x Float64)
(declare-const b (_ BitVec 8))
(define-fun fpZero () Float64 (_ +zero 11 53))
(define-fun isNatural ((x Float64)) Bool
  (and (not (fp.isNaN x)) (not (fp.isInfinite x)) (fp.leq fpZero x) (fp.eq (fp.roundToIntegral RTZ x) x)))
(define-fun fromU ((x (_ BitVec 64))) Float64 ((_ to_fp_unsigned 11 53) RNE x))
(define-fun y () Float64 (fp.add RNE (fp.mul RNE x (fromU #x0000000000000100)) (fromU ((_ zero_extend 56) b))))
(define-fun two45 () Float64 (fromU #x0000200000000000))
(define-fun two53 () Float64 (fromU #x0020000000000000))

;; ---- Hypotheses
; x is a finite non-negative integer (accumulated length)
(assert (isNatural x))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (=> (fp.lt x two45) (= ((_ fp.to_ubv 64) RTZ y) (bvadd (bvmul ((_ fp.to_ubv 64) RTZ x) #x0000000000000100) ((_ zero_extend 56) b))))
    (=> (fp.lt x two45) (fp.lt y two53))
    (=> (fp.geq x two45) (fp.geq y two53)))))
(check-sat)
(exit)
