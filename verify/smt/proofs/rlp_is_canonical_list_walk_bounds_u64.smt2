;; ==========================================================================
;; Theorem : rlp_is_canonical_list_walk_bounds_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL 64-bit states of isCanonicalRecursive's long-list walk that pass the header
;;   guards (as in rlp_decode_long_form_bounds_u64) and the loop condition start <= offset <
;;   end_offset: end_offset = 1 + k + t <= input.len, input[offset ..] is a valid slice,
;;   and for any nonzero getItemLength result `item` (which is <= the slice length by
;;   rlp_get_item_length_no_overflow_u64) offset + item neither overflows nor exceeds
;;   input.len and strictly advances offset, so the walk terminates in bounds.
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
;; --- [zig] packages/voltaire-zig/src/primitives/Rlp/Rlp.zig:787 (getItemLength)
;;   | fn getItemLength(input: []const u8) usize {
;;   |     if (input.len == 0) return 0;
;;   | 
;;   |     const prefix = input[0];
;;   | 
;;   |     // Single byte (0x00 - 0x7f)
;;   |     if (prefix <= 0x7f) {
;;   |         return 1;
;;   |     }
;;   | 
;;   |     // String 0-55 bytes (0x80 - 0xb7)
;;   |     if (prefix <= 0xb7) {
;;   |         const length = prefix - 0x80;
;;   |         if (input.len < 1 + length) return 0;
;;   |         return 1 + length;
;;   |     }
;;   | 
;;   |     // String > 55 bytes (0xb8 - 0xbf)
;;   |     if (prefix <= 0xbf) {
;;   |         const length_of_length = prefix - 0xb7;
;;   |         if (input.len < 1 + length_of_length) return 0;
;;   | 
;;   |         const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return 0;
;;   |         // Compare against the remaining bytes: `1 + length_of_length + total_length`
;;   |         // can overflow usize before the check (verify/smt rlp_get_item_length_no_overflow).
;;   |         if (total_length > input.len - 1 - length_of_length) return 0;
;;   |         return 1 + length_of_length + total_length;
;;   |     }
;;   | 
;;   |     // List 0-55 bytes (0xc0 - 0xf7)
;;   |     if (prefix <= 0xf7) {
;;   |         const length = prefix - 0xc0;
;;   |         if (input.len < 1 + length) return 0;
;;   |         return 1 + length;
;;   |     }
;;   | 
;;   |     // List > 55 bytes (0xf8 - 0xff)
;;   |     const length_of_length = prefix - 0xf7;
;;   |     if (input.len < 1 + length_of_length) return 0;
;;   | 
;;   |     const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return 0;
;;   |     if (total_length > input.len - 1 - length_of_length) return 0;
;;   |     return 1 + length_of_length + total_length;
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const L (_ BitVec 64))
(declare-const k (_ BitVec 64))
(declare-const t (_ BitVec 64))
(declare-const off (_ BitVec 64))
(declare-const item (_ BitVec 64))
(define-fun one () (_ BitVec 64) #x0000000000000001)
(define-fun endOff () (_ BitVec 64) (bvadd (bvadd one k) t))
(define-fun wide ((x (_ BitVec 64))) (_ BitVec 66) ((_ zero_extend 2) x))

;; ---- Hypotheses
; input.len != 0
(assert (not (= L #x0000000000000000)))
; k in [1, 8]
(assert (and (bvuge k one) (bvule k #x0000000000000008)))
; guard: !(input.len - 1 < length_of_length)
(assert (not (bvult (bvsub L one) k)))
; guard: !(total_length < 56)
(assert (bvuge t #x0000000000000038))
; guard: !(input.len - 1 - length_of_length < total_length)
(assert (not (bvult (bvsub (bvsub L one) k) t)))
; loop: offset starts at 1 + length_of_length and only grows
(assert (bvuge off (bvadd one k)))
; loop condition: offset < end_offset
(assert (bvult off endOff))
; getItemLength(input[offset..]) result is nonzero (else return false)
(assert (not (= item #x0000000000000000)))
; getItemLength postcondition: item <= input[offset..].len
(assert (bvule item (bvsub L off)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvule (bvadd (bvadd (wide one) (wide k)) (wide t)) (wide L))
    (bvule off L)
    (bvule (bvadd (wide off) (wide item)) (wide L))
    (bvugt (bvadd off item) off))))
(check-sat)
(exit)
