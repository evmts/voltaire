;; ==========================================================================
;; Theorem : abi_decode_bytes_dynamic_bounds_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL 64-bit cursor positions p <= data.len and u256 length words that pass
;;   decode_bytes_dynamic's guards (cast to usize, validateAllocationSize, length <= data.len - p,
;;   length != 0, readBytes(padded_length) succeeds): `length + 31` never overflows (the
;;   checked add cannot fail), padded_length is a multiple of 32 with
;;   length <= padded_length <= length + 31 and <= MAX_ABI_LENGTH (the second
;;   validateAllocationSize can never fail), p + padded_length <= data.len, and the
;;   returned data[0 .. length] lies inside the padded slice.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig:464 (decode_bytes_dynamic)
;;   | fn decode_bytes_dynamic(allocator: std.mem.Allocator, cursor: *Cursor, static_position: usize) AbiError![]u8 {
;;   |     var offset_cursor = try cursor.followOffset(static_position);
;;   | 
;;   |     const length = try offset_cursor.readU256Word();
;;   |     const length_usize = std.math.cast(usize, length) orelse return AbiError.OutOfBounds;
;;   | 
;;   |     // Reject before allocating: first the DoS limit, then lengths the
;;   |     // remaining data cannot hold.
;;   |     try validateAllocationSize(length_usize);
;;   |     if (length_usize > offset_cursor.data.len - offset_cursor.position) return AbiError.OutOfBounds;
;;   | 
;;   |     // Count the payload against the budget shared by the whole decode call
;;   |     try offset_cursor.chargeBytes(length_usize);
;;   | 
;;   |     if (length_usize == 0) {
;;   |         return try allocator.alloc(u8, 0);
;;   |     }
;;   | 
;;   |     // Calculate padded length (round up to 32-byte boundary)
;;   |     const padded_length = (std.math.add(usize, length_usize, 31) catch return AbiError.OutOfBounds) / 32 * 32;
;;   |     try validateAllocationSize(padded_length);
;;   | 
;;   |     const data = try offset_cursor.readBytes(padded_length);
;;   | 
;;   |     // Only return the actual data, not the padding
;;   |     const result = try allocator.alloc(u8, length_usize);
;;   |     @memcpy(result, data[0..length_usize]);
;;   |     return result;
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig:47 (validateAllocationSize)
;;   | fn validateAllocationSize(size: usize) AbiError!void {
;;   |     if (size > MAX_ABI_LENGTH) {
;;   |         return AbiError.MaxLengthExceeded;
;;   |     }
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig:116 (Cursor.readBytes)
;;   |     pub fn readBytes(self: *Cursor, len: usize) AbiError![]const u8 {
;;   |         if (len > self.data.len or self.position > self.data.len - len) return AbiError.OutOfBounds;
;;   |         const result = self.data[self.position .. self.position + len];
;;   |         self.position += len;
;;   |         return result;
;;   |     }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const p (_ BitVec 64))
(declare-const dlen (_ BitVec 64))
(declare-const lenWord Word)
(define-fun len () (_ BitVec 64) ((_ extract 63 0) lenWord))
(define-fun MAX () (_ BitVec 64) #x0000000000a00000)
(define-fun padded () (_ BitVec 64) (bvmul (bvudiv (bvadd len #x000000000000001f) #x0000000000000020) #x0000000000000020))
(define-fun wide ((x (_ BitVec 64))) (_ BitVec 65) ((_ zero_extend 1) x))

;; ---- Hypotheses
; cursor invariant after a successful readU256Word: position <= data.len
(assert (bvule p dlen))
; std.math.cast(usize, length) succeeded
(assert (bvule lenWord #x000000000000000000000000000000000000000000000000ffffffffffffffff))
; validateAllocationSize(length_usize)
(assert (bvule len MAX))
; guard: !(length_usize > data.len - position)
(assert (bvule len (bvsub dlen p)))
; length_usize != 0
(assert (not (= len #x0000000000000000)))
; readBytes(padded_length) passed its guard
(assert (not (or (bvugt padded dlen) (bvugt p (bvsub dlen padded)))))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvule (bvadd (wide len) (_ bv31 65)) (_ bv18446744073709551615 65))
    (= (bvurem padded #x0000000000000020) #x0000000000000000)
    (bvule len padded)
    (bvule (bvsub padded len) #x000000000000001f)
    (bvule padded MAX)
    (bvule (bvadd (wide p) (wide padded)) (wide dlen)))))
(check-sat)
(exit)
