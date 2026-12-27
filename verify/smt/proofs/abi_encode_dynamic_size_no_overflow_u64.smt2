;; ==========================================================================
;; Theorem : abi_encode_dynamic_size_no_overflow_u64
;; Suite   : verify/smt/run_smt_suite.py (generated; do not edit by hand)
;; Claim   :
;;   For ALL 64-bit slice lengths (a Zig slice is at most maxInt(isize) bytes):
;;   encode_dynamic_parameter's `(length + 31) / 32 * 32` and `32 + padded_length` never
;;   overflow, padded_length >= length so the copy into result[32 .. 32 + length] is in
;;   bounds, and when validateAllocationSize(total_size) passes, length <= MAX_ABI_LENGTH - 32,
;;   so safeIntCast(u64, length) cannot fail.
;; Method  : assert hypotheses and NOT(claim). Expected `unsat`: no
;;           counterexample exists over the whole input space.
;; Modelled production source (pinned in verify/smt/model_pins.json):
;; --- [zig] packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig:963 (encode_dynamic_parameter)
;;   | fn encode_dynamic_parameter(allocator: std.mem.Allocator, value: AbiValue) ![]u8 {
;;   |     switch (value) {
;;   |         .string => |val| {
;;   |             // Length + data, padded to 32-byte boundary
;;   |             const length = val.len;
;;   |             const total_size = try sizeAdd(32, try paddedSize(length));
;;   | 
;;   |             try validateAllocationSize(total_size);
;;   | 
;;   |             var result = try allocator.alloc(u8, total_size);
;;   |             errdefer allocator.free(result);
;;   |             @memset(result, 0);
;;   | 
;;   |             // Encode length
;;   |             var length_bytes: [32]u8 = undefined;
;;   |             @memset(&length_bytes, 0);
;;   |             const length_u64 = try safeIntCast(u64, length);
;;   |             std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
;;   |             @memcpy(result[0..32], &length_bytes);
;;   | 
;;   |             // Encode data
;;   |             @memcpy(result[32 .. 32 + length], val);
;;   | 
;;   |             return result;
;;   |         },
;;   |         .bytes => |val| {
;;   |             // Same as string
;;   |             const length = val.len;
;;   |             const total_size = try sizeAdd(32, try paddedSize(length));
;;   | 
;;   |             try validateAllocationSize(total_size);
;;   | 
;;   |             var result = try allocator.alloc(u8, total_size);
;;   |             errdefer allocator.free(result);
;;   |             @memset(result, 0);
;;   | 
;;   |             // Encode length
;;   |             var length_bytes: [32]u8 = undefined;
;;   |             @memset(&length_bytes, 0);
;;   |             const length_u64 = try safeIntCast(u64, length);
;;   |             std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
;;   |             @memcpy(result[0..32], &length_bytes);
;;   | 
;;   |             // Encode data
;;   |             @memcpy(result[32 .. 32 + length], val);
;;   | 
;;   |             return result;
;;   |         },
;;   |         .@"uint256[]" => |val| {
;;   |             // Length + array elements
;;   |             const length = val.len;
;;   |             const total_size = try sizeAdd(32, try sizeMul(length, 32));
;;   | 
;;   |             try validateAllocationSize(total_size);
;;   | 
;;   |             var result = try allocator.alloc(u8, total_size);
;;   |             errdefer allocator.free(result);
;;   |             @memset(result, 0);
;;   | 
;;   |             // Encode length
;;   |             var length_bytes: [32]u8 = undefined;
;;   |             @memset(&length_bytes, 0);
;;   |             const length_u64 = try safeIntCast(u64, length);
;;   |             std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
;;   |             @memcpy(result[0..32], &length_bytes);
;;   | 
;;   |             // Encode elements
;;   |             for (val, 0..) |elem, i| {
;;   |                 var elem_bytes: [32]u8 = undefined;
;;   |                 std.mem.writeInt(u256, &elem_bytes, elem, .big);
;;   |                 @memcpy(result[32 + (i * 32) .. 32 + ((i + 1) * 32)], &elem_bytes);
;;   |             }
;;   | 
;;   |             return result;
;;   |         },
;;   |         .@"bytes32[]" => |val| {
;;   |             // Length + array elements
;;   |             const length = val.len;
;;   |             const total_size = try sizeAdd(32, try sizeMul(length, 32));
;;   | 
;;   |             try validateAllocationSize(total_size);
;;   | 
;;   |             var result = try allocator.alloc(u8, total_size);
;;   |             errdefer allocator.free(result);
;;   |             @memset(result, 0);
;;   | 
;;   |             // Encode length
;;   |             var length_bytes: [32]u8 = undefined;
;;   |             @memset(&length_bytes, 0);
;;   |             const length_u64 = try safeIntCast(u64, length);
;;   |             std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
;;   |             @memcpy(result[0..32], &length_bytes);
;;   | 
;;   |             // Encode elements (bytes32 values are left-aligned)
;;   |             for (val, 0..) |elem, i| {
;;   |                 @memcpy(result[32 + (i * 32) .. 32 + ((i + 1) * 32)], &elem);
;;   |             }
;;   | 
;;   |             return result;
;;   |         },
;;   |         .@"address[]" => |val| {
;;   |             const length = val.len;
;;   |             const total_size = try sizeAdd(32, try sizeMul(length, 32));
;;   | 
;;   |             try validateAllocationSize(total_size);
;;   | 
;;   |             var result = try allocator.alloc(u8, total_size);
;;   |             errdefer allocator.free(result);
;;   |             @memset(result, 0);
;;   | 
;;   |             // Encode length
;;   |             var length_bytes: [32]u8 = undefined;
;;   |             @memset(&length_bytes, 0);
;;   |             const length_u64 = try safeIntCast(u64, length);
;;   |             std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
;;   |             @memcpy(result[0..32], &length_bytes);
;;   | 
;;   |             // Encode elements
;;   |             for (val, 0..) |elem, i| {
;;   |                 @memcpy(result[32 + (i * 32) + 12 .. 32 + ((i + 1) * 32)], &elem.bytes);
;;   |             }
;;   | 
;;   |             return result;
;;   |         },
;;   |         .@"string[]" => |val| {
;;   |             const length = val.len;
;;   | 
;;   |             // First pass: calculate total size needed
;;   |             // Array length word + one offset word per element (checked: on
;;   |             // wasm32 aliased element slices can otherwise wrap usize)
;;   |             var total_size: usize = try sizeAdd(32, try sizeMul(length, 32));
;;   | 
;;   |             try validateAllocationSize(try sizeMul(length, @sizeOf(usize)));
;;   |             var string_sizes = try allocator.alloc(usize, length);
;;   |             defer allocator.free(string_sizes);
;;   | 
;;   |             for (val, 0..) |str, i| {
;;   |                 string_sizes[i] = try sizeAdd(32, try paddedSize(str.len)); // Length + data
;;   |                 total_size = try sizeAdd(total_size, string_sizes[i]);
;;   |             }
;;   | 
;;   |             try validateAllocationSize(total_size);
;;   | 
;;   |             var result = try allocator.alloc(u8, total_size);
;;   |             errdefer allocator.free(result);
;;   |             @memset(result, 0);
;;   | 
;;   |             // Encode array length
;;   |             var length_bytes: [32]u8 = undefined;
;;   |             @memset(&length_bytes, 0);
;;   |             const length_u64 = try safeIntCast(u64, length);
;;   |             std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
;;   |             @memcpy(result[0..32], &length_bytes);
;;   | 
;;   |             // Calculate offsets and encode offset pointers
;;   |             var current_offset: usize = length * 32;
;;   |             for (0..length) |i| {
;;   |                 var offset_bytes: [32]u8 = undefined;
;;   |                 @memset(&offset_bytes, 0);
;;   |                 const offset_u64 = try safeIntCast(u64, current_offset);
;;   |                 std.mem.writeInt(u64, offset_bytes[24..32], offset_u64, .big);
;;   |                 @memcpy(result[32 + (i * 32) .. 32 + ((i + 1) * 32)], &offset_bytes);
;;   |                 current_offset += string_sizes[i];
;;   |             }
;;   | 
;;   |             // Encode string data
;;   |             var data_offset: usize = 32 + (length * 32);
;;   |             for (val, 0..) |str, i| {
;;   |                 const str_len = str.len;
;;   | 
;;   |                 // String length
;;   |                 var str_length_bytes: [32]u8 = undefined;
;;   |                 @memset(&str_length_bytes, 0);
;;   |                 const str_len_u64 = try safeIntCast(u64, str_len);
;;   |                 std.mem.writeInt(u64, str_length_bytes[24..32], str_len_u64, .big);
;;   |                 @memcpy(result[data_offset .. data_offset + 32], &str_length_bytes);
;;   | 
;;   |                 // String data
;;   |                 @memcpy(result[data_offset + 32 .. data_offset + 32 + str_len], str);
;;   | 
;;   |                 data_offset += string_sizes[i];
;;   |             }
;;   | 
;;   |             return result;
;;   |         },
;;   |         .@"bool[]" => |val| {
;;   |             const length = val.len;
;;   |             const total_size = try sizeAdd(32, try sizeMul(length, 32));
;;   | 
;;   |             try validateAllocationSize(total_size);
;;   | 
;;   |             var result = try allocator.alloc(u8, total_size);
;;   |             errdefer allocator.free(result);
;;   |             @memset(result, 0);
;;   | 
;;   |             // Encode length
;;   |             var length_bytes: [32]u8 = undefined;
;;   |             @memset(&length_bytes, 0);
;;   |             const length_u64 = try safeIntCast(u64, length);
;;   |             std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
;;   |             @memcpy(result[0..32], &length_bytes);
;;   | 
;;   |             // Encode elements
;;   |             for (val, 0..) |elem, i| {
;;   |                 result[32 + ((i + 1) * 32) - 1] = if (elem) 1 else 0;
;;   |             }
;;   | 
;;   |             return result;
;;   |         },
;;   |         .@"uint256[][]" => |val| {
;;   |             const length = val.len;
;;   | 
;;   |             // First pass: calculate total size needed
;;   |             var total_size: usize = try sizeAdd(32, try sizeMul(length, 32));
;;   | 
;;   |             try validateAllocationSize(try sizeMul(length, @sizeOf(usize)));
;;   |             var array_sizes = try allocator.alloc(usize, length);
;;   |             defer allocator.free(array_sizes);
;;   | 
;;   |             for (val, 0..) |arr, i| {
;;   |                 array_sizes[i] = try sizeAdd(32, try sizeMul(arr.len, 32)); // Length + data
;;   |                 total_size = try sizeAdd(total_size, array_sizes[i]);
;;   |             }
;;   | 
;;   |             try validateAllocationSize(total_size);
;;   | 
;;   |             var result = try allocator.alloc(u8, total_size);
;;   |             errdefer allocator.free(result);
;;   |             @memset(result, 0);
;;   | 
;;   |             // Encode array length
;;   |             var length_bytes: [32]u8 = undefined;
;;   |             @memset(&length_bytes, 0);
;;   |             const length_u64 = try safeIntCast(u64, length);
;;   |             std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
;;   |             @memcpy(result[0..32], &length_bytes);
;;   | 
;;   |             // Calculate offsets and encode offset pointers
;;   |             var current_offset: usize = length * 32;
;;   |             for (0..length) |i| {
;;   |                 var offset_bytes: [32]u8 = undefined;
;;   |                 @memset(&offset_bytes, 0);
;;   |                 const offset_u64 = try safeIntCast(u64, current_offset);
;;   |                 std.mem.writeInt(u64, offset_bytes[24..32], offset_u64, .big);
;;   |                 @memcpy(result[32 + (i * 32) .. 32 + ((i + 1) * 32)], &offset_bytes);
;;   |                 current_offset += array_sizes[i];
;;   |             }
;;   | 
;;   |             // Encode nested array data
;;   |             var data_offset: usize = 32 + (length * 32);
;;   |             for (val, 0..) |arr, i| {
;;   |                 const arr_len = arr.len;
;;   | 
;;   |                 // Array length
;;   |                 var arr_length_bytes: [32]u8 = undefined;
;;   |                 @memset(&arr_length_bytes, 0);
;;   |                 const arr_len_u64 = try safeIntCast(u64, arr_len);
;;   |                 std.mem.writeInt(u64, arr_length_bytes[24..32], arr_len_u64, .big);
;;   |                 @memcpy(result[data_offset .. data_offset + 32], &arr_length_bytes);
;;   | 
;;   |                 // Array elements
;;   |                 for (arr, 0..) |elem, j| {
;;   |                     var elem_bytes: [32]u8 = undefined;
;;   |                     std.mem.writeInt(u256, &elem_bytes, elem, .big);
;;   |                     @memcpy(result[data_offset + 32 + (j * 32) .. data_offset + 32 + ((j + 1) * 32)], &elem_bytes);
;;   |                 }
;;   | 
;;   |                 data_offset += array_sizes[i];
;;   |             }
;;   | 
;;   |             return result;
;;   |         },
;;   |         else => {
;;   |             return AbiError.InvalidType;
;;   |         },
;;   |     }
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig:47 (validateAllocationSize)
;;   | fn validateAllocationSize(size: usize) AbiError!void {
;;   |     if (size > MAX_ABI_LENGTH) {
;;   |         return AbiError.MaxLengthExceeded;
;;   |     }
;;   | }
;; --- [zig] packages/voltaire-zig/src/primitives/Abi/abi_encoding.zig:28 (safeIntCast)
;;   | fn safeIntCast(comptime T: type, value: anytype) AbiError!T {
;;   |     const value_info = @typeInfo(@TypeOf(value));
;;   |     const target_info = @typeInfo(T);
;;   | 
;;   |     if ((value_info != .int and value_info != .comptime_int) or target_info != .int) {
;;   |         return AbiError.IntegerCastOverflow;
;;   |     }
;;   | 
;;   |     const max_value = std.math.maxInt(T);
;;   |     const min_value = if (target_info.int.signedness == .signed) std.math.minInt(T) else 0;
;;   | 
;;   |     if (value > max_value or value < min_value) {
;;   |         return AbiError.IntegerCastOverflow;
;;   |     }
;;   | 
;;   |     return @intCast(value);
;;   | }
;; ==========================================================================
(set-info :smt-lib-version 2.6)
(set-info :status unsat)
(set-logic QF_BV)
(define-sort Word () (_ BitVec 256))

(declare-const len (_ BitVec 64))
(define-fun padded () (_ BitVec 64) (bvmul (bvudiv (bvadd len #x000000000000001f) #x0000000000000020) #x0000000000000020))
(define-fun total () (_ BitVec 64) (bvadd #x0000000000000020 padded))
(define-fun wide ((x (_ BitVec 64))) (_ BitVec 65) ((_ zero_extend 1) x))

;; ---- Hypotheses
; slice length <= maxInt(isize)
(assert (bvule len #x7fffffffffffffff))

;; ---- Negated claim (a model would be a counterexample)
(assert (not (and
    (bvule (bvadd (wide len) (_ bv31 65)) (_ bv18446744073709551615 65))
    (bvule (bvmul (wide (bvudiv (bvadd len #x000000000000001f) #x0000000000000020)) (_ bv32 65)) (_ bv18446744073709551615 65))
    (bvule (bvadd (_ bv32 65) (wide padded)) (_ bv18446744073709551615 65))
    (bvuge padded len)
    (bvule (bvadd (wide len) (_ bv32 65)) (wide total))
    (=> (bvule total #x0000000000a00000) (bvule len #x00000000009fffe0)))))
(check-sat)
(exit)
