;; ==========================================================================
;; Theorem : abi_decode_array_head_bound_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL 64-bit element positions ep <= data.len and lengths passing decode_array's
;;   `length > (data.len - elements_position) / 32` rejection: the 32-byte head words of all
;;   elements fit, ep + 32 * length <= data.len, with no overflow in 32 * length.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig:504 (decode_array)
;;   | fn decode_array(allocator: std.mem.Allocator, cursor: *Cursor, element_type: AbiType, static_position: usize, depth: usize) AbiError![]AbiValue {
;;   |     try validateRecursionDepth(depth);
;;   | 
;;   |     var offset_cursor = try cursor.followOffset(static_position);
;;   | 
;;   |     const length = try offset_cursor.readU256Word();
;;   |     const length_usize = std.math.cast(usize, length) orelse return AbiError.OutOfBounds;
;;   | 
;;   |     // Elements are encoded as a tuple that starts right after the length
;;   |     // word. Offsets of dynamic elements are relative to that position, not
;;   |     // to the enclosing tuple.
;;   |     const elements_position = offset_cursor.position;
;;   | 
;;   |     // Validate total allocation size
;;   |     const total_size = std.math.mul(usize, length_usize, @sizeOf(AbiValue)) catch return AbiError.OutOfBounds;
;;   |     try validateAllocationSize(total_size);
;;   | 
;;   |     // Every element takes at least one 32-byte head word. Reject lengths the
;;   |     // remaining data cannot hold before allocating anything.
;;   |     if (length_usize > (offset_cursor.data.len - elements_position) / 32) return AbiError.OutOfBounds;
;;   | 
;;   |     // Count the elements against the budget shared by the whole decode call
;;   |     try offset_cursor.chargeElements(length_usize);
;;   | 
;;   |     var result = try allocator.alloc(AbiValue, length_usize);
;;   |     var decoded: usize = 0;
;;   |     errdefer {
;;   |         for (result[0..decoded]) |value| freeAbiValue(allocator, value);
;;   |         allocator.free(result);
;;   |     }
;;   | 
;;   |     for (0..length_usize) |i| {
;;   |         result[i] = try decode_parameter(allocator, &offset_cursor, element_type, elements_position, depth + 1);
;;   |         decoded += 1;
;;   |     }
;;   | 
;;   |     return result;
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const ep (_ BitVec 64))
(declare-const dlen (_ BitVec 64))
(declare-const len (_ BitVec 64))
(define-fun wide ((x (_ BitVec 64))) (_ BitVec 70) ((_ zero_extend 6) x))

;; ---- Hypotheses
; cursor invariant: elements_position <= data.len
(assert (bvule ep dlen))
; guard: !(length > (data.len - elements_position) / 32)
(assert (bvule len (bvudiv (bvsub dlen ep) #x0000000000000020)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvule (bvmul (wide len) (_ bv32 70)) (_ bv18446744073709551615 70))
    (bvule (bvadd (wide ep) (bvmul (wide len) (_ bv32 70))) (wide dlen)))))
(check-sat)
(exit)
