;; ==========================================================================
;; Theorem : rlp_decode_long_form_bounds_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL 64-bit input.len L, length-of-length k in [1, 8] and payload length t that
;;   pass _decode's long-form guards (L >= 1, !(L - 1 < k), t >= 56, !(L - 1 - k < t)):
;;   `L - 1` and `L - 1 - k` never underflow, input[1] is in bounds, and 1 + k + t neither
;;   overflows nor exceeds L, so the slices input[1 .. 1 + k], input[1 + k .. 1 + k + t]
;;   and the remainder input[1 + k + t ..] are all in bounds. The same guards protect
;;   isCanonicalRecursive's long forms.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Rlp/Rlp.zig:314 (_decode)
;;   | fn _decode(allocator: Allocator, input: []const u8, depth: u32) !Decoded {
;;   |     if (input.len == 0) {
;;   |         return RlpError.InputTooShort;
;;   |     }
;;   | 
;;   |     // Check recursion depth to prevent stack overflow
;;   |     if (depth >= MAX_RLP_DEPTH) {
;;   |         return RlpError.RecursionDepthExceeded;
;;   |     }
;;   | 
;;   |     const prefix = input[0];
;;   | 
;;   |     // Single byte (0x00 - 0x7f)
;;   |     if (prefix <= 0x7f) {
;;   |         const result = try allocator.alloc(u8, 1);
;;   |         result[0] = prefix;
;;   |         return Decoded{
;;   |             .data = Data{ .String = result },
;;   |             .remainder = input[1..],
;;   |         };
;;   |     }
;;   | 
;;   |     // String 0-55 bytes (0x80 - 0xb7)
;;   |     if (prefix <= 0xb7) {
;;   |         const length = prefix - 0x80;
;;   | 
;;   |         if (input.len - 1 < length) {
;;   |             return RlpError.InputTooShort;
;;   |         }
;;   | 
;;   |         // Empty string
;;   |         if (prefix == 0x80) {
;;   |             return Decoded{
;;   |                 .data = Data{ .String = try allocator.dupe(u8, &.{}) },
;;   |                 .remainder = input[1..],
;;   |             };
;;   |         }
;;   | 
;;   |         // Enforce canonical representation: single byte < 0x80 should be encoded as itself
;;   |         if (length == 1 and input[1] < 0x80) {
;;   |             return RlpError.NonCanonicalSize;
;;   |         }
;;   | 
;;   |         const data = try allocator.alloc(u8, length);
;;   |         @memcpy(data, input[1 .. 1 + length]);
;;   | 
;;   |         return Decoded{
;;   |             .data = Data{ .String = data },
;;   |             .remainder = input[1 + length ..],
;;   |         };
;;   |     }
;;   | 
;;   |     // String > 55 bytes (0xb8 - 0xbf)
;;   |     if (prefix <= 0xbf) {
;;   |         const length_of_length = prefix - 0xb7;
;;   | 
;;   |         if (input.len - 1 < length_of_length) {
;;   |             return RlpError.InputTooShort;
;;   |         }
;;   | 
;;   |         // Check for leading zeros in the length
;;   |         if (input[1] == 0) {
;;   |             return RlpError.LeadingZeros;
;;   |         }
;;   | 
;;   |         // A length that does not fit in usize exceeds any input: too short.
;;   |         const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return RlpError.InputTooShort;
;;   | 
;;   |         // Enforce canonical representation: if length < 56, should use the short form
;;   |         if (total_length < 56) {
;;   |             return RlpError.NonCanonicalSize;
;;   |         }
;;   | 
;;   |         if (input.len - 1 - length_of_length < total_length) {
;;   |             return RlpError.InputTooShort;
;;   |         }
;;   | 
;;   |         const data = try allocator.alloc(u8, total_length);
;;   |         @memcpy(data, input[1 + length_of_length .. 1 + length_of_length + total_length]);
;;   | 
;;   |         return Decoded{
;;   |             .data = Data{ .String = data },
;;   |             .remainder = input[1 + length_of_length + total_length ..],
;;   |         };
;;   |     }
;;   | 
;;   |     // List 0-55 bytes (0xc0 - 0xf7)
;;   |     if (prefix <= 0xf7) {
;;   |         const length = prefix - 0xc0;
;;   | 
;;   |         if (input.len - 1 < length) {
;;   |             return RlpError.InputTooShort;
;;   |         }
;;   | 
;;   |         if (length == 0) {
;;   |             return Decoded{
;;   |                 .data = Data{ .List = try allocator.alloc(Data, 0) },
;;   |                 .remainder = input[1..],
;;   |             };
;;   |         }
;;   | 
;;   |         var items = std.ArrayList(Data).empty;
;;   |         errdefer {
;;   |             // Clean up already allocated items on error
;;   |             for (items.items) |item| {
;;   |                 item.deinit(allocator);
;;   |             }
;;   |             items.deinit(allocator);
;;   |         }
;;   | 
;;   |         var remaining = input[1 .. 1 + length];
;;   |         while (remaining.len > 0) {
;;   |             const decoded = try _decode(allocator, remaining, depth + 1);
;;   |             items.append(allocator, decoded.data) catch |err| {
;;   |                 // Not yet owned by `items`: free it or it leaks on OOM
;;   |                 decoded.data.deinit(allocator);
;;   |                 return err;
;;   |             };
;;   |             remaining = decoded.remainder;
;;   |         }
;;   | 
;;   |         return Decoded{
;;   |             .data = Data{ .List = try items.toOwnedSlice(allocator) },
;;   |             .remainder = input[1 + length ..],
;;   |         };
;;   |     }
;;   | 
;;   |     // List > 55 bytes (0xf8 - 0xff)
;;   |     if (prefix <= 0xff) {
;;   |         const length_of_length = prefix - 0xf7;
;;   | 
;;   |         if (input.len - 1 < length_of_length) {
;;   |             return RlpError.InputTooShort;
;;   |         }
;;   | 
;;   |         // Check for leading zeros in the length
;;   |         if (input[1] == 0) {
;;   |             return RlpError.LeadingZeros;
;;   |         }
;;   | 
;;   |         // A length that does not fit in usize exceeds any input: too short.
;;   |         const total_length = readLongLength(usize, input[1 .. 1 + length_of_length]) orelse return RlpError.InputTooShort;
;;   | 
;;   |         // Enforce canonical representation: if length < 56, should use the short form
;;   |         if (total_length < 56) {
;;   |             return RlpError.NonCanonicalSize;
;;   |         }
;;   | 
;;   |         if (input.len - 1 - length_of_length < total_length) {
;;   |             return RlpError.InputTooShort;
;;   |         }
;;   | 
;;   |         var items = std.ArrayList(Data).empty;
;;   |         errdefer {
;;   |             // Clean up already allocated items on error
;;   |             for (items.items) |item| {
;;   |                 item.deinit(allocator);
;;   |             }
;;   |             items.deinit(allocator);
;;   |         }
;;   | 
;;   |         var remaining = input[1 + length_of_length .. 1 + length_of_length + total_length];
;;   |         while (remaining.len > 0) {
;;   |             const decoded = try _decode(allocator, remaining, depth + 1);
;;   |             items.append(allocator, decoded.data) catch |err| {
;;   |                 // Not yet owned by `items`: free it or it leaks on OOM
;;   |                 decoded.data.deinit(allocator);
;;   |                 return err;
;;   |             };
;;   |             remaining = decoded.remainder;
;;   |         }
;;   | 
;;   |         return Decoded{
;;   |             .data = Data{ .List = try items.toOwnedSlice(allocator) },
;;   |             .remainder = input[1 + length_of_length + total_length ..],
;;   |         };
;;   |     }
;;   | 
;;   |     return RlpError.UnexpectedInput;
;;   | }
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
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const L (_ BitVec 64))
(declare-const k (_ BitVec 64))
(declare-const t (_ BitVec 64))
(define-fun one () (_ BitVec 64) #x0000000000000001)
(define-fun wide ((x (_ BitVec 64))) (_ BitVec 66) ((_ zero_extend 2) x))

;; ---- Hypotheses
; input.len != 0 (checked first)
(assert (not (= L #x0000000000000000)))
; rlp_prefix_classes_partition: k in [1, 8]
(assert (and (bvuge k one) (bvule k #x0000000000000008)))
; guard: !(input.len - 1 < length_of_length)
(assert (not (bvult (bvsub L one) k)))
; guard: !(total_length < 56)
(assert (bvuge t #x0000000000000038))
; guard: !(input.len - 1 - length_of_length < total_length)
(assert (not (bvult (bvsub (bvsub L one) k) t)))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvuge L one)
    (bvuge (bvsub L one) k)
    (bvuge L #x0000000000000002)
    (bvule (bvadd (bvadd (wide one) (wide k)) (wide t)) (wide L))
    (bvule (bvadd one k) (bvadd (bvadd one k) t)))))
(check-sat)
(exit)
