;; ==========================================================================
;; Theorem : rlp_is_canonical_header_ts_zig_agree
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL inputs of length L (a typed-array length, <= 2^53 - 1), prefix p, header bytes
;;   b1..b8 and depth: Zig isCanonicalRecursive and TS isCanonical make the SAME decision for
;;   the item header (depth limit 32 vs `depth > 31`, single byte, short-string bounds and
;;   the prefixed-single-byte rule, long-form bounds, leading-zero rule, short-form rule)
;;   before either starts walking list children.
;; Notes   :
;;   The TS `length = length * 256 + byte` accumulation is modelled as exact integer
;;   arithmetic; js_double_length_accum_exact_or_huge
;;   and js_double_rlp_length_guard_exact prove IEEE-754 rounding cannot change these comparisons.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Rlp/Rlp.zig:653 (isCanonicalRecursive)
;;   | fn isCanonicalRecursive(input: []const u8, depth: u32) bool {
;;   |     if (input.len == 0) return false;
;;   |     if (depth >= MAX_RLP_DEPTH) return false;
;;   | 
;;   |     const prefix = input[0];
;;   | 
;;   |     // Single byte (0x00 - 0x7f)
;;   |     if (prefix <= 0x7f) {
;;   |         return true;
;;   |     }
;;   | 
;;   |     // String 0-55 bytes (0x80 - 0xb7)
;;   |     if (prefix <= 0xb7) {
;;   |         const length = prefix - 0x80;
;;   | 
;;   |         if (input.len - 1 < length) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         // Non-canonical: single byte < 0x80 should not be prefixed
;;   |         if (length == 1 and input.len > 1 and input[1] < 0x80) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         return true;
;;   |     }
;;   | 
;;   |     // String > 55 bytes (0xb8 - 0xbf)
;;   |     if (prefix <= 0xbf) {
;;   |         const length_of_length = prefix - 0xb7;
;;   | 
;;   |         if (input.len - 1 < length_of_length) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         // Non-canonical: leading zeros in length
;;   |         if (input[1] == 0) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return false;
;;   | 
;;   |         // Non-canonical: < 56 bytes should use short form
;;   |         if (total_length < 56) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         if (input.len - 1 - length_of_length < total_length) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         return true;
;;   |     }
;;   | 
;;   |     // List 0-55 bytes (0xc0 - 0xf7)
;;   |     if (prefix <= 0xf7) {
;;   |         const length = prefix - 0xc0;
;;   | 
;;   |         if (input.len - 1 < length) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         // Recursively validate list items
;;   |         var offset: usize = 1;
;;   |         while (offset < 1 + length) {
;;   |             const item_length = getItemLength(input[offset..]);
;;   |             if (item_length == 0) return false;
;;   |             if (!isCanonicalRecursive(input[offset .. offset + item_length], depth + 1)) {
;;   |                 return false;
;;   |             }
;;   |             offset += item_length;
;;   |         }
;;   | 
;;   |         return offset == 1 + length;
;;   |     }
;;   | 
;;   |     // List > 55 bytes (0xf8 - 0xff)
;;   |     if (prefix <= 0xff) {
;;   |         const length_of_length = prefix - 0xf7;
;;   | 
;;   |         if (input.len - 1 < length_of_length) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         // Non-canonical: leading zeros in length
;;   |         if (input[1] == 0) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return false;
;;   | 
;;   |         // Non-canonical: < 56 bytes should use short form
;;   |         if (total_length < 56) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         if (input.len - 1 - length_of_length < total_length) {
;;   |             return false;
;;   |         }
;;   | 
;;   |         // Recursively validate list items
;;   |         var offset: usize = 1 + length_of_length;
;;   |         const end_offset = 1 + length_of_length + total_length;
;;   |         while (offset < end_offset) {
;;   |             const item_length = getItemLength(input[offset..]);
;;   |             if (item_length == 0) return false;
;;   |             if (!isCanonicalRecursive(input[offset .. offset + item_length], depth + 1)) {
;;   |                 return false;
;;   |             }
;;   |             offset += item_length;
;;   |         }
;;   | 
;;   |         return offset == end_offset;
;;   |     }
;;   | 
;;   |     return false;
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Rlp/Rlp.zig:776 (readLongLength)
;;   | fn readLongLength(comptime T: type, bytes: []const u8) ?T {
;;   |     var total: T = 0;
;;   |     for (bytes) |byte| {
;;   |         const shifted = @shlWithOverflow(total, 8);
;;   |         if (shifted[1] != 0) return null;
;;   |         total = shifted[0] | byte;
;;   |     }
;;   |     return total;
;;   | }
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
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const b1 (_ BitVec 8))
(declare-const b2 (_ BitVec 8))
(declare-const b3 (_ BitVec 8))
(declare-const b4 (_ BitVec 8))
(declare-const b5 (_ BitVec 8))
(declare-const b6 (_ BitVec 8))
(declare-const b7 (_ BitVec 8))
(declare-const b8 (_ BitVec 8))
(declare-const L (_ BitVec 64))
(declare-const p (_ BitVec 8))
(declare-const depth (_ BitVec 32))
(define-fun c0 () Bool (bvule p #x7f))
(define-fun c1 () Bool (and (not c0) (bvule p #xb7)))
(define-fun c2 () Bool (and (not (bvule p #xb7)) (bvule p #xbf)))
(define-fun c3 () Bool (and (not (bvule p #xbf)) (bvule p #xf7)))
(define-fun c4 () Bool (and (not (bvule p #xf7)) (bvule p #xff)))
(define-fun zlovf1 () Bool (or false (not (= ((_ extract 63 56) #x0000000000000000) #x00))))
(define-fun zlacc1 () (_ BitVec 64) (bvor (bvshl #x0000000000000000 #x0000000000000008) ((_ zero_extend 56) b1)))
(define-fun zlovf2 () Bool (or zlovf1 (not (= ((_ extract 63 56) zlacc1) #x00))))
(define-fun zlacc2 () (_ BitVec 64) (bvor (bvshl zlacc1 #x0000000000000008) ((_ zero_extend 56) b2)))
(define-fun zlovf3 () Bool (or zlovf2 (not (= ((_ extract 63 56) zlacc2) #x00))))
(define-fun zlacc3 () (_ BitVec 64) (bvor (bvshl zlacc2 #x0000000000000008) ((_ zero_extend 56) b3)))
(define-fun zlovf4 () Bool (or zlovf3 (not (= ((_ extract 63 56) zlacc3) #x00))))
(define-fun zlacc4 () (_ BitVec 64) (bvor (bvshl zlacc3 #x0000000000000008) ((_ zero_extend 56) b4)))
(define-fun zlovf5 () Bool (or zlovf4 (not (= ((_ extract 63 56) zlacc4) #x00))))
(define-fun zlacc5 () (_ BitVec 64) (bvor (bvshl zlacc4 #x0000000000000008) ((_ zero_extend 56) b5)))
(define-fun zlovf6 () Bool (or zlovf5 (not (= ((_ extract 63 56) zlacc5) #x00))))
(define-fun zlacc6 () (_ BitVec 64) (bvor (bvshl zlacc5 #x0000000000000008) ((_ zero_extend 56) b6)))
(define-fun zlovf7 () Bool (or zlovf6 (not (= ((_ extract 63 56) zlacc6) #x00))))
(define-fun zlacc7 () (_ BitVec 64) (bvor (bvshl zlacc6 #x0000000000000008) ((_ zero_extend 56) b7)))
(define-fun zlovf8 () Bool (or zlovf7 (not (= ((_ extract 63 56) zlacc7) #x00))))
(define-fun zlacc8 () (_ BitVec 64) (bvor (bvshl zlacc7 #x0000000000000008) ((_ zero_extend 56) b8)))
(define-fun ts1 () (_ BitVec 72) ((_ zero_extend 64) b1))
(define-fun ts2 () (_ BitVec 72) ((_ zero_extend 56) (concat b1 b2)))
(define-fun ts3 () (_ BitVec 72) ((_ zero_extend 48) (concat b1 b2 b3)))
(define-fun ts4 () (_ BitVec 72) ((_ zero_extend 40) (concat b1 b2 b3 b4)))
(define-fun ts5 () (_ BitVec 72) ((_ zero_extend 32) (concat b1 b2 b3 b4 b5)))
(define-fun ts6 () (_ BitVec 72) ((_ zero_extend 24) (concat b1 b2 b3 b4 b5 b6)))
(define-fun ts7 () (_ BitVec 72) ((_ zero_extend 16) (concat b1 b2 b3 b4 b5 b6 b7)))
(define-fun ts8 () (_ BitVec 72) ((_ zero_extend 8) (concat b1 b2 b3 b4 b5 b6 b7 b8)))
(define-fun u ((x (_ BitVec 8))) (_ BitVec 64) ((_ zero_extend 56) x))
(define-fun one () (_ BitVec 64) #x0000000000000001)
(define-fun shortLen () (_ BitVec 8) (ite c1 (bvsub p #x80) (bvsub p #xc0)))
(define-fun lol () (_ BitVec 8) (ite c2 (bvsub p #xb7) (bvsub p #xf7)))
(define-fun zigTotal () (_ BitVec 64) (ite (= lol #x01) zlacc1 (ite (= lol #x02) zlacc2 (ite (= lol #x03) zlacc3 (ite (= lol #x04) zlacc4 (ite (= lol #x05) zlacc5 (ite (= lol #x06) zlacc6 (ite (= lol #x07) zlacc7 zlacc8))))))))
(define-fun zigNull () Bool (ite (= lol #x01) zlovf1 (ite (= lol #x02) zlovf2 (ite (= lol #x03) zlovf3 (ite (= lol #x04) zlovf4 (ite (= lol #x05) zlovf5 (ite (= lol #x06) zlovf6 (ite (= lol #x07) zlovf7 zlovf8))))))))
(define-fun tsTotal () (_ BitVec 72) (ite (= lol #x01) ts1 (ite (= lol #x02) ts2 (ite (= lol #x03) ts3 (ite (= lol #x04) ts4 (ite (= lol #x05) ts5 (ite (= lol #x06) ts6 (ite (= lol #x07) ts7 ts8))))))))
; ---- Zig isCanonicalRecursive header decision (true = accept or walk children)
(define-fun zigShortStr () Bool
  (and (not (bvult (bvsub L one) (u shortLen)))
       (not (and (= shortLen #x01) (bvugt L one) (bvult b1 #x80)))))
(define-fun zigLong () Bool
  (and (not (bvult (bvsub L one) (u lol))) (not (= b1 #x00)) (not zigNull)
       (not (bvult zigTotal #x0000000000000038))
       (not (bvult (bvsub (bvsub L one) (u lol)) zigTotal))))
(define-fun zigShortList () Bool (not (bvult (bvsub L one) (u shortLen))))
(define-fun zigAccept () Bool
  (and (not (= L #x0000000000000000)) (not (bvuge depth #x00000020))
       (ite c0 true (ite c1 zigShortStr (ite c3 zigShortList zigLong)))))
; ---- TS isCanonical header decision (exact integers; JS rounding: js_double_* theorems)
(define-fun tsL () (_ BitVec 72) ((_ zero_extend 8) L))
(define-fun tsShortStr () Bool
  (and (not (and (= shortLen #x01) (bvugt L one) (bvult b1 #x80)))
       (not (bvult tsL (bvadd #x000000000000000001 ((_ zero_extend 64) shortLen))))))
(define-fun tsLong () Bool
  (and (not (bvult tsL (bvadd #x000000000000000001 ((_ zero_extend 64) lol)))) (not (= b1 #x00))
       (not (bvult tsTotal #x000000000000000038))
       (not (bvult tsL (bvadd (bvadd #x000000000000000001 ((_ zero_extend 64) lol)) tsTotal)))))
(define-fun tsShortList () Bool (not (bvult tsL (bvadd #x000000000000000001 ((_ zero_extend 64) shortLen)))))
(define-fun tsAccept () Bool
  (and (not (= L #x0000000000000000)) (not (bvugt depth #x0000001f))
       (ite c0 true (ite c1 tsShortStr (ite c3 tsShortList tsLong)))))

;; ---- Hypotheses
; typed-array length is a safe integer: L <= 2^53 - 1
(assert (bvule L #x001fffffffffffff))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (= zigAccept tsAccept)))
(check-sat)
(exit)
