;; ==========================================================================
;; Theorem : rlp_encode_length_roundtrip_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL byte lengths len >= 56 on 64-bit usize (encodeBytes' long-form branch):
;;   encodeLength emits k in [1, 8] bytes, big-endian, first byte nonzero; the header
;;   0xb7 + k is in [0xb8, 0xbf] (a long-string prefix, `@intCast(len_bytes.len)` fits u8);
;;   and _decode's long-string path reads back length-of-length k, does NOT raise
;;   LeadingZeros (input[1] != 0) or NonCanonicalSize (len >= 56), and readLongLength over
;;   the emitted bytes returns exactly len.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Rlp/Rlp.zig:256 (encodeBytes)
;;   | pub fn encodeBytes(allocator: Allocator, bytes: []const u8) ![]u8 {
;;   |     // If a single byte less than 0x80, return as is
;;   |     if (bytes.len == 1 and bytes[0] < 0x80) {
;;   |         const result = try allocator.alloc(u8, 1);
;;   |         result[0] = bytes[0];
;;   |         return result;
;;   |     }
;;   | 
;;   |     // If string is 0-55 bytes long, return [0x80+len, data]
;;   |     if (bytes.len < 56) {
;;   |         const result = try allocator.alloc(u8, 1 + bytes.len);
;;   |         result[0] = 0x80 + @as(u8, @intCast(bytes.len));
;;   |         @memcpy(result[1..], bytes);
;;   |         return result;
;;   |     }
;;   | 
;;   |     // If string is >55 bytes long, return [0xb7+len(len(data)), len(data), data]
;;   |     const len_bytes = try encodeLength(allocator, bytes.len);
;;   |     defer allocator.free(len_bytes);
;;   | 
;;   |     const result = try allocator.alloc(u8, 1 + len_bytes.len + bytes.len);
;;   |     result[0] = 0xb7 + @as(u8, @intCast(len_bytes.len));
;;   |     @memcpy(result[1 .. 1 + len_bytes.len], len_bytes);
;;   |     @memcpy(result[1 + len_bytes.len ..], bytes);
;;   | 
;;   |     return result;
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Rlp/Rlp.zig:285 (encodeLength)
;;   | pub fn encodeLength(allocator: Allocator, length: usize) ![]u8 {
;;   |     var len_bytes = std.ArrayList(u8).empty;
;;   |     defer len_bytes.deinit(allocator);
;;   | 
;;   |     var temp = length;
;;   |     while (temp > 0) {
;;   |         try len_bytes.insert(allocator, 0, @as(u8, @intCast(temp & 0xff)));
;;   |         temp >>= 8;
;;   |     }
;;   | 
;;   |     return try len_bytes.toOwnedSlice(allocator);
;;   | }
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
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const len (_ BitVec 64))
(define-fun t0 () (_ BitVec 64) (bvlshr len #x0000000000000000))
(define-fun e0 () (_ BitVec 8) ((_ extract 7 0) (bvand t0 #x00000000000000ff)))
(define-fun t1 () (_ BitVec 64) (bvlshr len #x0000000000000008))
(define-fun e1 () (_ BitVec 8) ((_ extract 7 0) (bvand t1 #x00000000000000ff)))
(define-fun t2 () (_ BitVec 64) (bvlshr len #x0000000000000010))
(define-fun e2 () (_ BitVec 8) ((_ extract 7 0) (bvand t2 #x00000000000000ff)))
(define-fun t3 () (_ BitVec 64) (bvlshr len #x0000000000000018))
(define-fun e3 () (_ BitVec 8) ((_ extract 7 0) (bvand t3 #x00000000000000ff)))
(define-fun t4 () (_ BitVec 64) (bvlshr len #x0000000000000020))
(define-fun e4 () (_ BitVec 8) ((_ extract 7 0) (bvand t4 #x00000000000000ff)))
(define-fun t5 () (_ BitVec 64) (bvlshr len #x0000000000000028))
(define-fun e5 () (_ BitVec 8) ((_ extract 7 0) (bvand t5 #x00000000000000ff)))
(define-fun t6 () (_ BitVec 64) (bvlshr len #x0000000000000030))
(define-fun e6 () (_ BitVec 8) ((_ extract 7 0) (bvand t6 #x00000000000000ff)))
(define-fun t7 () (_ BitVec 64) (bvlshr len #x0000000000000038))
(define-fun e7 () (_ BitVec 8) ((_ extract 7 0) (bvand t7 #x00000000000000ff)))
(define-fun k () (_ BitVec 8) (bvadd (ite (= t0 #x0000000000000000) #x00 #x01) (ite (= t1 #x0000000000000000) #x00 #x01) (ite (= t2 #x0000000000000000) #x00 #x01) (ite (= t3 #x0000000000000000) #x00 #x01) (ite (= t4 #x0000000000000000) #x00 #x01) (ite (= t5 #x0000000000000000) #x00 #x01) (ite (= t6 #x0000000000000000) #x00 #x01) (ite (= t7 #x0000000000000000) #x00 #x01)))
(define-fun k1ovf1 () Bool (or false (not (= ((_ extract 63 56) #x0000000000000000) #x00))))
(define-fun k1acc1 () (_ BitVec 64) (bvor (bvshl #x0000000000000000 #x0000000000000008) ((_ zero_extend 56) e0)))
(define-fun k2ovf1 () Bool (or false (not (= ((_ extract 63 56) #x0000000000000000) #x00))))
(define-fun k2acc1 () (_ BitVec 64) (bvor (bvshl #x0000000000000000 #x0000000000000008) ((_ zero_extend 56) e1)))
(define-fun k2ovf2 () Bool (or k2ovf1 (not (= ((_ extract 63 56) k2acc1) #x00))))
(define-fun k2acc2 () (_ BitVec 64) (bvor (bvshl k2acc1 #x0000000000000008) ((_ zero_extend 56) e0)))
(define-fun k3ovf1 () Bool (or false (not (= ((_ extract 63 56) #x0000000000000000) #x00))))
(define-fun k3acc1 () (_ BitVec 64) (bvor (bvshl #x0000000000000000 #x0000000000000008) ((_ zero_extend 56) e2)))
(define-fun k3ovf2 () Bool (or k3ovf1 (not (= ((_ extract 63 56) k3acc1) #x00))))
(define-fun k3acc2 () (_ BitVec 64) (bvor (bvshl k3acc1 #x0000000000000008) ((_ zero_extend 56) e1)))
(define-fun k3ovf3 () Bool (or k3ovf2 (not (= ((_ extract 63 56) k3acc2) #x00))))
(define-fun k3acc3 () (_ BitVec 64) (bvor (bvshl k3acc2 #x0000000000000008) ((_ zero_extend 56) e0)))
(define-fun k4ovf1 () Bool (or false (not (= ((_ extract 63 56) #x0000000000000000) #x00))))
(define-fun k4acc1 () (_ BitVec 64) (bvor (bvshl #x0000000000000000 #x0000000000000008) ((_ zero_extend 56) e3)))
(define-fun k4ovf2 () Bool (or k4ovf1 (not (= ((_ extract 63 56) k4acc1) #x00))))
(define-fun k4acc2 () (_ BitVec 64) (bvor (bvshl k4acc1 #x0000000000000008) ((_ zero_extend 56) e2)))
(define-fun k4ovf3 () Bool (or k4ovf2 (not (= ((_ extract 63 56) k4acc2) #x00))))
(define-fun k4acc3 () (_ BitVec 64) (bvor (bvshl k4acc2 #x0000000000000008) ((_ zero_extend 56) e1)))
(define-fun k4ovf4 () Bool (or k4ovf3 (not (= ((_ extract 63 56) k4acc3) #x00))))
(define-fun k4acc4 () (_ BitVec 64) (bvor (bvshl k4acc3 #x0000000000000008) ((_ zero_extend 56) e0)))
(define-fun k5ovf1 () Bool (or false (not (= ((_ extract 63 56) #x0000000000000000) #x00))))
(define-fun k5acc1 () (_ BitVec 64) (bvor (bvshl #x0000000000000000 #x0000000000000008) ((_ zero_extend 56) e4)))
(define-fun k5ovf2 () Bool (or k5ovf1 (not (= ((_ extract 63 56) k5acc1) #x00))))
(define-fun k5acc2 () (_ BitVec 64) (bvor (bvshl k5acc1 #x0000000000000008) ((_ zero_extend 56) e3)))
(define-fun k5ovf3 () Bool (or k5ovf2 (not (= ((_ extract 63 56) k5acc2) #x00))))
(define-fun k5acc3 () (_ BitVec 64) (bvor (bvshl k5acc2 #x0000000000000008) ((_ zero_extend 56) e2)))
(define-fun k5ovf4 () Bool (or k5ovf3 (not (= ((_ extract 63 56) k5acc3) #x00))))
(define-fun k5acc4 () (_ BitVec 64) (bvor (bvshl k5acc3 #x0000000000000008) ((_ zero_extend 56) e1)))
(define-fun k5ovf5 () Bool (or k5ovf4 (not (= ((_ extract 63 56) k5acc4) #x00))))
(define-fun k5acc5 () (_ BitVec 64) (bvor (bvshl k5acc4 #x0000000000000008) ((_ zero_extend 56) e0)))
(define-fun k6ovf1 () Bool (or false (not (= ((_ extract 63 56) #x0000000000000000) #x00))))
(define-fun k6acc1 () (_ BitVec 64) (bvor (bvshl #x0000000000000000 #x0000000000000008) ((_ zero_extend 56) e5)))
(define-fun k6ovf2 () Bool (or k6ovf1 (not (= ((_ extract 63 56) k6acc1) #x00))))
(define-fun k6acc2 () (_ BitVec 64) (bvor (bvshl k6acc1 #x0000000000000008) ((_ zero_extend 56) e4)))
(define-fun k6ovf3 () Bool (or k6ovf2 (not (= ((_ extract 63 56) k6acc2) #x00))))
(define-fun k6acc3 () (_ BitVec 64) (bvor (bvshl k6acc2 #x0000000000000008) ((_ zero_extend 56) e3)))
(define-fun k6ovf4 () Bool (or k6ovf3 (not (= ((_ extract 63 56) k6acc3) #x00))))
(define-fun k6acc4 () (_ BitVec 64) (bvor (bvshl k6acc3 #x0000000000000008) ((_ zero_extend 56) e2)))
(define-fun k6ovf5 () Bool (or k6ovf4 (not (= ((_ extract 63 56) k6acc4) #x00))))
(define-fun k6acc5 () (_ BitVec 64) (bvor (bvshl k6acc4 #x0000000000000008) ((_ zero_extend 56) e1)))
(define-fun k6ovf6 () Bool (or k6ovf5 (not (= ((_ extract 63 56) k6acc5) #x00))))
(define-fun k6acc6 () (_ BitVec 64) (bvor (bvshl k6acc5 #x0000000000000008) ((_ zero_extend 56) e0)))
(define-fun k7ovf1 () Bool (or false (not (= ((_ extract 63 56) #x0000000000000000) #x00))))
(define-fun k7acc1 () (_ BitVec 64) (bvor (bvshl #x0000000000000000 #x0000000000000008) ((_ zero_extend 56) e6)))
(define-fun k7ovf2 () Bool (or k7ovf1 (not (= ((_ extract 63 56) k7acc1) #x00))))
(define-fun k7acc2 () (_ BitVec 64) (bvor (bvshl k7acc1 #x0000000000000008) ((_ zero_extend 56) e5)))
(define-fun k7ovf3 () Bool (or k7ovf2 (not (= ((_ extract 63 56) k7acc2) #x00))))
(define-fun k7acc3 () (_ BitVec 64) (bvor (bvshl k7acc2 #x0000000000000008) ((_ zero_extend 56) e4)))
(define-fun k7ovf4 () Bool (or k7ovf3 (not (= ((_ extract 63 56) k7acc3) #x00))))
(define-fun k7acc4 () (_ BitVec 64) (bvor (bvshl k7acc3 #x0000000000000008) ((_ zero_extend 56) e3)))
(define-fun k7ovf5 () Bool (or k7ovf4 (not (= ((_ extract 63 56) k7acc4) #x00))))
(define-fun k7acc5 () (_ BitVec 64) (bvor (bvshl k7acc4 #x0000000000000008) ((_ zero_extend 56) e2)))
(define-fun k7ovf6 () Bool (or k7ovf5 (not (= ((_ extract 63 56) k7acc5) #x00))))
(define-fun k7acc6 () (_ BitVec 64) (bvor (bvshl k7acc5 #x0000000000000008) ((_ zero_extend 56) e1)))
(define-fun k7ovf7 () Bool (or k7ovf6 (not (= ((_ extract 63 56) k7acc6) #x00))))
(define-fun k7acc7 () (_ BitVec 64) (bvor (bvshl k7acc6 #x0000000000000008) ((_ zero_extend 56) e0)))
(define-fun k8ovf1 () Bool (or false (not (= ((_ extract 63 56) #x0000000000000000) #x00))))
(define-fun k8acc1 () (_ BitVec 64) (bvor (bvshl #x0000000000000000 #x0000000000000008) ((_ zero_extend 56) e7)))
(define-fun k8ovf2 () Bool (or k8ovf1 (not (= ((_ extract 63 56) k8acc1) #x00))))
(define-fun k8acc2 () (_ BitVec 64) (bvor (bvshl k8acc1 #x0000000000000008) ((_ zero_extend 56) e6)))
(define-fun k8ovf3 () Bool (or k8ovf2 (not (= ((_ extract 63 56) k8acc2) #x00))))
(define-fun k8acc3 () (_ BitVec 64) (bvor (bvshl k8acc2 #x0000000000000008) ((_ zero_extend 56) e5)))
(define-fun k8ovf4 () Bool (or k8ovf3 (not (= ((_ extract 63 56) k8acc3) #x00))))
(define-fun k8acc4 () (_ BitVec 64) (bvor (bvshl k8acc3 #x0000000000000008) ((_ zero_extend 56) e4)))
(define-fun k8ovf5 () Bool (or k8ovf4 (not (= ((_ extract 63 56) k8acc4) #x00))))
(define-fun k8acc5 () (_ BitVec 64) (bvor (bvshl k8acc4 #x0000000000000008) ((_ zero_extend 56) e3)))
(define-fun k8ovf6 () Bool (or k8ovf5 (not (= ((_ extract 63 56) k8acc5) #x00))))
(define-fun k8acc6 () (_ BitVec 64) (bvor (bvshl k8acc5 #x0000000000000008) ((_ zero_extend 56) e2)))
(define-fun k8ovf7 () Bool (or k8ovf6 (not (= ((_ extract 63 56) k8acc6) #x00))))
(define-fun k8acc7 () (_ BitVec 64) (bvor (bvshl k8acc6 #x0000000000000008) ((_ zero_extend 56) e1)))
(define-fun k8ovf8 () Bool (or k8ovf7 (not (= ((_ extract 63 56) k8acc7) #x00))))
(define-fun k8acc8 () (_ BitVec 64) (bvor (bvshl k8acc7 #x0000000000000008) ((_ zero_extend 56) e0)))
(define-fun firstLenByte () (_ BitVec 8) (ite (= k #x01) e0 (ite (= k #x02) e1 (ite (= k #x03) e2 (ite (= k #x04) e3 (ite (= k #x05) e4 (ite (= k #x06) e5 (ite (= k #x07) e6 e7))))))))
(define-fun decoded () (_ BitVec 64) (ite (= k #x01) k1acc1 (ite (= k #x02) k2acc2 (ite (= k #x03) k3acc3 (ite (= k #x04) k4acc4 (ite (= k #x05) k5acc5 (ite (= k #x06) k6acc6 (ite (= k #x07) k7acc7 k8acc8))))))))
(define-fun decodedNull () Bool (ite (= k #x01) k1ovf1 (ite (= k #x02) k2ovf2 (ite (= k #x03) k3ovf3 (ite (= k #x04) k4ovf4 (ite (= k #x05) k5ovf5 (ite (= k #x06) k6ovf6 (ite (= k #x07) k7ovf7 k8ovf8))))))))
(define-fun header () (_ BitVec 8) (bvadd #xb7 k))
(define-fun p () (_ BitVec 8) header)
(define-fun c0 () Bool (bvule p #x7f))
(define-fun c1 () Bool (and (not c0) (bvule p #xb7)))
(define-fun c2 () Bool (and (not (bvule p #xb7)) (bvule p #xbf)))
(define-fun c3 () Bool (and (not (bvule p #xbf)) (bvule p #xf7)))
(define-fun c4 () Bool (and (not (bvule p #xf7)) (bvule p #xff)))

;; ---- Hypotheses
; encodeBytes long-form branch: !(len == 1 and b < 0x80) and !(len < 56)
(assert (bvuge len #x0000000000000038))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (and (bvuge k #x01) (bvule k #x08))
    c2
    (= (bvsub p #xb7) k)
    (not (= firstLenByte #x00))
    (not decodedNull)
    (= decoded len))))
(check-sat)
(exit)
