;; ==========================================================================
;; Theorem : rlp_ts_validate_item_bounds
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL offsets 0 <= offset < end <= 2^53 - 1, prefixes p and header bytes: whenever TS
;;   validateItem (getRlpItemLength.js) returns a length `total`, offset + total <= end and
;;   total >= 1; readLongLength reads bytes[offset + 1 .. offset + lol] inside [offset, end);
;;   and one child step of the list loop (child < payloadEnd, child item 1 <= c <=
;;   payloadEnd - child by the same postcondition) advances child strictly and stays
;;   <= payloadEnd = offset + total <= end, so the loop ends exactly at payloadEnd.
;; Notes   :
;;   Exact-integer model of JS numbers; see js_double_* for the IEEE-754 justification.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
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
;; --- [ts] packages/voltaire-ts/src/primitives/Rlp/getRlpItemLength.js:59 (validateItem)
;;   | function validateItem(bytes, offset, end, depth) {
;;   | 	if (depth >= MAX_DEPTH) {
;;   | 		throw new RlpDecodingError(
;;   | 			`Maximum recursion depth ${MAX_DEPTH} exceeded`,
;;   | 			{
;;   | 				code: "RLP_RECURSION_DEPTH_EXCEEDED",
;;   | 				context: { depth, maxDepth: MAX_DEPTH },
;;   | 			},
;;   | 		);
;;   | 	}
;;   | 
;;   | 	const available = end - offset;
;;   | 	const prefix = bytes[offset];
;;   | 	if (available <= 0 || prefix === undefined) {
;;   | 		throw new RlpDecodingError("Cannot decode empty input", {
;;   | 			code: "RLP_INPUT_TOO_SHORT",
;;   | 			context: { offset },
;;   | 		});
;;   | 	}
;;   | 
;;   | 	// Single byte [0x00, 0x7f]
;;   | 	if (prefix <= 0x7f) {
;;   | 		return 1;
;;   | 	}
;;   | 
;;   | 	/** @type {number} */
;;   | 	let headerLength;
;;   | 	/** @type {number} */
;;   | 	let payloadLength;
;;   | 
;;   | 	if (prefix <= 0xb7) {
;;   | 		// Short string [0x80, 0xb7]
;;   | 		headerLength = 1;
;;   | 		payloadLength = prefix - 0x80;
;;   | 		if (payloadLength === 1 && available > 1) {
;;   | 			const nextByte = /** @type {number} */ (bytes[offset + 1]);
;;   | 			if (nextByte < 0x80) {
;;   | 				throw new RlpDecodingError(
;;   | 					"Single byte < 0x80 should not be prefixed",
;;   | 					{
;;   | 						code: "RLP_NON_CANONICAL_SIZE",
;;   | 						context: { prefix, nextByte, offset },
;;   | 					},
;;   | 				);
;;   | 			}
;;   | 		}
;;   | 	} else if (prefix <= 0xbf) {
;;   | 		// Long string [0xb8, 0xbf]
;;   | 		headerLength = 1 + (prefix - 0xb7);
;;   | 		payloadLength = readLongLength(bytes, offset, end, prefix - 0xb7, "String");
;;   | 	} else if (prefix <= 0xf7) {
;;   | 		// Short list [0xc0, 0xf7]
;;   | 		headerLength = 1;
;;   | 		payloadLength = prefix - 0xc0;
;;   | 	} else {
;;   | 		// Long list [0xf8, 0xff]
;;   | 		headerLength = 1 + (prefix - 0xf7);
;;   | 		payloadLength = readLongLength(bytes, offset, end, prefix - 0xf7, "List");
;;   | 	}
;;   | 
;;   | 	const total = headerLength + payloadLength;
;;   | 	if (available < total) {
;;   | 		throw new RlpDecodingError(`Expected ${total} bytes, got ${available}`, {
;;   | 			code: "RLP_INPUT_TOO_SHORT",
;;   | 			context: { expected: total, actual: available, offset },
;;   | 		});
;;   | 	}
;;   | 
;;   | 	if (prefix >= 0xc0) {
;;   | 		// Children must tile the list payload exactly. Each child is bounded by
;;   | 		// the payload end, so a child that overruns its parent is rejected.
;;   | 		const payloadEnd = offset + total;
;;   | 		let child = offset + headerLength;
;;   | 		while (child < payloadEnd) {
;;   | 			child += validateItem(bytes, child, payloadEnd, depth + 1);
;;   | 		}
;;   | 	}
;;   | 
;;   | 	return total;
;;   | }
;; --- [ts] packages/voltaire-ts/src/primitives/Rlp/getRlpItemLength.js:153 (getRlpItemLength)
;;   | export function getRlpItemLength(bytes) {
;;   | 	if (bytes.length === 0) {
;;   | 		throw new RlpDecodingError("Cannot decode empty input", {
;;   | 			code: "RLP_INPUT_TOO_SHORT",
;;   | 		});
;;   | 	}
;;   | 	return validateItem(bytes, 0, bytes.length, 0);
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
(declare-const off (_ BitVec 72))
(declare-const end (_ BitVec 72))
(declare-const p (_ BitVec 8))
(declare-const child (_ BitVec 72))
(declare-const c (_ BitVec 72))
(define-fun c0 () Bool (bvule p #x7f))
(define-fun c1 () Bool (and (not c0) (bvule p #xb7)))
(define-fun c2 () Bool (and (not (bvule p #xb7)) (bvule p #xbf)))
(define-fun c3 () Bool (and (not (bvule p #xbf)) (bvule p #xf7)))
(define-fun c4 () Bool (and (not (bvule p #xf7)) (bvule p #xff)))
(define-fun ts1 () (_ BitVec 72) ((_ zero_extend 64) b1))
(define-fun ts2 () (_ BitVec 72) ((_ zero_extend 56) (concat b1 b2)))
(define-fun ts3 () (_ BitVec 72) ((_ zero_extend 48) (concat b1 b2 b3)))
(define-fun ts4 () (_ BitVec 72) ((_ zero_extend 40) (concat b1 b2 b3 b4)))
(define-fun ts5 () (_ BitVec 72) ((_ zero_extend 32) (concat b1 b2 b3 b4 b5)))
(define-fun ts6 () (_ BitVec 72) ((_ zero_extend 24) (concat b1 b2 b3 b4 b5 b6)))
(define-fun ts7 () (_ BitVec 72) ((_ zero_extend 16) (concat b1 b2 b3 b4 b5 b6 b7)))
(define-fun ts8 () (_ BitVec 72) ((_ zero_extend 8) (concat b1 b2 b3 b4 b5 b6 b7 b8)))
(define-fun u ((x (_ BitVec 8))) (_ BitVec 72) ((_ zero_extend 64) x))
(define-fun one () (_ BitVec 72) #x000000000000000001)
(define-fun available () (_ BitVec 72) (bvsub end off))
(define-fun lol () (_ BitVec 8) (ite c2 (bvsub p #xb7) (bvsub p #xf7)))
(define-fun length () (_ BitVec 72) (ite (= lol #x01) ts1 (ite (= lol #x02) ts2 (ite (= lol #x03) ts3 (ite (= lol #x04) ts4 (ite (= lol #x05) ts5 (ite (= lol #x06) ts6 (ite (= lol #x07) ts7 ts8))))))))
; readLongLength throws unless available >= 1 + lol, bytes[offset+1] != 0 and length >= 56
(define-fun longOk () Bool (and (bvuge available (bvadd one (u lol))) (not (= b1 #x00)) (bvuge length #x000000000000000038)))
(define-fun headerLength () (_ BitVec 72) (ite (or c1 c3) one (bvadd one (u lol))))
(define-fun payloadLength () (_ BitVec 72)
  (ite c1 (u (bvsub p #x80)) (ite c3 (u (bvsub p #xc0)) length)))
(define-fun total () (_ BitVec 72) (ite c0 one (bvadd headerLength payloadLength)))
; the prefixed-single-byte check only throws; it does not change total
(define-fun returns () Bool (and (ite (or c2 c4) longOk true) (not (bvult available total))))
(define-fun payloadEnd () (_ BitVec 72) (bvadd off total))

;; ---- Hypotheses
; indices are safe integers
(assert (bvule end #x00001fffffffffffff))
; available = end - offset > 0 (else throws)
(assert (bvult off end))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (=> returns (and (bvuge total one) (bvule (bvadd off total) end)))
    (=> (and (or c2 c4) longOk) (bvult (bvadd off (u lol)) end))
    (=> (and returns (bvuge p #xc0) (bvuge child (bvadd off headerLength)) (bvult child payloadEnd) (bvuge c one) (bvule c (bvsub payloadEnd child))) (and (bvugt (bvadd child c) child) (bvule (bvadd child c) end))))))
(check-sat)
(exit)
