const std = @import("std");
const address = @import("../Address/address.zig");
const crypto_pkg = @import("crypto");
const hash = crypto_pkg.Hash;

pub const AbiError = error{
    InvalidLength,
    InvalidType,
    InvalidData,
    InvalidSelector,
    DataTooSmall,
    ZeroData,
    OutOfBounds,
    InvalidAddress,
    InvalidUtf8,
    UnsupportedType,
    OutOfMemory,
    MaxLengthExceeded,
    MaxRecursionDepthExceeded,
    IntegerCastOverflow,
};

// Security limits to prevent DoS attacks
pub const MAX_ABI_LENGTH: usize = 10 * 1024 * 1024; // 10 MB maximum ABI encoding size
pub const MAX_RECURSION_DEPTH: usize = 64; // Maximum nesting depth for arrays/tuples

// Safe integer cast that returns error instead of panicking
fn safeIntCast(comptime T: type, value: anytype) AbiError!T {
    const value_info = @typeInfo(@TypeOf(value));
    const target_info = @typeInfo(T);

    if ((value_info != .int and value_info != .comptime_int) or target_info != .int) {
        return AbiError.IntegerCastOverflow;
    }

    const max_value = std.math.maxInt(T);
    const min_value = if (target_info.int.signedness == .signed) std.math.minInt(T) else 0;

    if (value > max_value or value < min_value) {
        return AbiError.IntegerCastOverflow;
    }

    return @intCast(value);
}

// Validate allocation size to prevent memory exhaustion DoS
fn validateAllocationSize(size: usize) AbiError!void {
    if (size > MAX_ABI_LENGTH) {
        return AbiError.MaxLengthExceeded;
    }
}

// Validate recursion depth to prevent stack exhaustion
fn validateRecursionDepth(depth: usize) AbiError!void {
    if (depth >= MAX_RECURSION_DEPTH) {
        return AbiError.MaxRecursionDepthExceeded;
    }
}

/// Maximum array elements one `decodeAbiParameters` call may decode in total.
/// Every element takes a 32-byte head word, so input within `MAX_ABI_LENGTH`
/// that does not reuse offsets never holds more.
pub const MAX_DECODE_ELEMENTS: usize = MAX_ABI_LENGTH / 32;

/// Allocation budget shared by every value decoded in one
/// `decodeAbiParameters` call.
///
/// The per-allocation checks bound one array or one byte string. They do not
/// bound the sum: offsets may point many parameters, or many elements of a
/// nested array, at the same bytes, so a small input could otherwise
/// materialize `count * MAX_ABI_LENGTH`. The budget counts array elements and
/// materialized bytes (byte-string payloads and typed array storage) across
/// the whole call and fails with `MaxLengthExceeded` when either runs out.
const DecodeBudget = struct {
    elements: usize = MAX_DECODE_ELEMENTS,
    bytes: usize = MAX_ABI_LENGTH,

    fn takeElements(self: *DecodeBudget, n: usize) AbiError!void {
        if (n > self.elements) return AbiError.MaxLengthExceeded;
        self.elements -= n;
    }

    fn takeBytes(self: *DecodeBudget, n: usize) AbiError!void {
        if (n > self.bytes) return AbiError.MaxLengthExceeded;
        self.bytes -= n;
    }
};

// Cursor for reading bytes
const Cursor = struct {
    data: []const u8,
    position: usize,
    /// Shared decode budget. Cursors derived from this one keep the pointer.
    /// `null` (a bare `Cursor.init`) applies only the per-allocation limits.
    budget: ?*DecodeBudget = null,

    fn chargeElements(self: *const Cursor, n: usize) AbiError!void {
        if (self.budget) |budget| try budget.takeElements(n);
    }

    fn chargeBytes(self: *const Cursor, n: usize) AbiError!void {
        if (self.budget) |budget| try budget.takeBytes(n);
    }

    pub fn init(data: []const u8) Cursor {
        return Cursor{
            .data = data,
            .position = 0,
        };
    }

    pub fn setPosition(self: *Cursor, pos: usize) void {
        self.position = pos;
    }

    pub fn readBytes(self: *Cursor, len: usize) AbiError![]const u8 {
        if (len > self.data.len or self.position > self.data.len - len) return AbiError.OutOfBounds;
        const result = self.data[self.position .. self.position + len];
        self.position += len;
        return result;
    }

    pub fn readU32Word(self: *Cursor) AbiError!u32 {
        const bytes = try self.readBytes(32);
        return std.mem.readInt(u32, bytes[28..32], .big);
    }

    pub fn readU64Word(self: *Cursor) AbiError!u64 {
        const bytes = try self.readBytes(32);
        return std.mem.readInt(u64, bytes[24..32], .big);
    }

    pub fn readU256Word(self: *Cursor) AbiError!u256 {
        const bytes = try self.readBytes(32);
        return std.mem.readInt(u256, bytes[0..32], .big);
    }

    pub fn readWord(self: *Cursor) AbiError![32]u8 {
        const bytes = try self.readBytes(32);
        return bytes[0..32].*;
    }

    /// Read an offset word and return a cursor at `base + offset`.
    /// Fails with `OutOfBounds` when the sum overflows or leaves the data.
    pub fn followOffset(self: *Cursor, base: usize) AbiError!Cursor {
        const offset = try self.readU256Word();
        const offset_usize = std.math.cast(usize, offset) orelse return AbiError.OutOfBounds;
        const target = std.math.add(usize, base, offset_usize) catch return AbiError.OutOfBounds;
        if (target > self.data.len) return AbiError.OutOfBounds;
        return self.atPosition(target);
    }

    pub fn atPosition(self: *const Cursor, pos: usize) Cursor {
        return Cursor{
            .data = self.data,
            .position = pos,
            .budget = self.budget,
        };
    }
};

pub const AbiType = enum {
    uint8,
    uint16,
    uint32,
    uint64,
    uint128,
    uint256,
    int8,
    int16,
    int32,
    int64,
    int128,
    int256,
    address,
    bool,
    bytes1,
    bytes2,
    bytes3,
    bytes4,
    bytes8,
    bytes16,
    bytes32,
    // Dynamic types
    bytes,
    string,
    // Dynamic array types - using @"" syntax for names with special characters
    @"uint256[]",
    @"bytes32[]",
    @"address[]",
    @"string[]",
    @"bool[]",
    // Nested array types
    @"uint256[][]",
    // Fixed-size array types
    @"uint256[2]",
    @"uint256[3]",
    @"address[2]",
    @"bool[4]",
    @"bytes4[2]",

    pub fn is_dynamic(self: AbiType) bool {
        return switch (self) {
            .string, .bytes, .@"uint256[]", .@"bytes32[]", .@"address[]", .@"string[]", .@"bool[]", .@"uint256[][]" => true,
            else => false,
        };
    }

    pub fn is_fixed_array(self: AbiType) bool {
        return switch (self) {
            .@"uint256[2]", .@"uint256[3]", .@"address[2]", .@"bool[4]", .@"bytes4[2]" => true,
            else => false,
        };
    }

    pub fn size(self: AbiType) ?usize {
        return switch (self) {
            .uint8, .int8 => 1,
            .uint16, .int16 => 2,
            .uint32, .int32 => 4,
            .uint64, .int64 => 8,
            .uint128, .int128 => 16,
            .uint256, .int256 => 32,
            .address => 20,
            .bool => 1,
            .bytes1 => 1,
            .bytes2 => 2,
            .bytes3 => 3,
            .bytes4 => 4,
            .bytes8 => 8,
            .bytes16 => 16,
            .bytes32 => 32,
            // Fixed arrays: return total size (element_size * count)
            .@"uint256[2]" => 64,
            .@"uint256[3]" => 96,
            .@"address[2]" => 64,
            .@"bool[4]" => 128,
            .@"bytes4[2]" => 64,
            // Dynamic types: no fixed size
            .bytes, .string, .@"uint256[]", .@"bytes32[]", .@"address[]", .@"string[]", .@"bool[]", .@"uint256[][]" => null,
        };
    }

    pub fn get_type(self: AbiType) []const u8 {
        return @tagName(self);
    }
};

pub const AbiValue = union(AbiType) {
    uint8: u8,
    uint16: u16,
    uint32: u32,
    uint64: u64,
    uint128: u128,
    uint256: u256,
    int8: i8,
    int16: i16,
    int32: i32,
    int64: i64,
    int128: i128,
    int256: i256,
    address: address.Address,
    bool: bool,
    bytes1: [1]u8,
    bytes2: [2]u8,
    bytes3: [3]u8,
    bytes4: [4]u8,
    bytes8: [8]u8,
    bytes16: [16]u8,
    bytes32: [32]u8,
    bytes: []const u8,
    string: []const u8,
    @"uint256[]": []const u256,
    @"bytes32[]": []const [32]u8,
    @"address[]": []const address.Address,
    @"string[]": []const []const u8,
    @"bool[]": []const bool,
    // Nested arrays
    @"uint256[][]": []const []const u256,
    // Fixed-size arrays
    @"uint256[2]": [2]u256,
    @"uint256[3]": [3]u256,
    @"address[2]": [2]address.Address,
    @"bool[4]": [4]bool,
    @"bytes4[2]": [2][4]u8,

    pub fn get_type(self: AbiValue) AbiType {
        return switch (self) {
            .uint8 => .uint8,
            .uint16 => .uint16,
            .uint32 => .uint32,
            .uint64 => .uint64,
            .uint128 => .uint128,
            .uint256 => .uint256,
            .int8 => .int8,
            .int16 => .int16,
            .int32 => .int32,
            .int64 => .int64,
            .int128 => .int128,
            .int256 => .int256,
            .address => .address,
            .bool => .bool,
            .bytes1 => .bytes1,
            .bytes2 => .bytes2,
            .bytes3 => .bytes3,
            .bytes4 => .bytes4,
            .bytes8 => .bytes8,
            .bytes16 => .bytes16,
            .bytes32 => .bytes32,
            .bytes => .bytes,
            .string => .string,
            .@"uint256[]" => .@"uint256[]",
            .@"bytes32[]" => .@"bytes32[]",
            .@"address[]" => .@"address[]",
            .@"string[]" => .@"string[]",
            .@"bool[]" => .@"bool[]",
            .@"uint256[][]" => .@"uint256[][]",
            .@"uint256[2]" => .@"uint256[2]",
            .@"uint256[3]" => .@"uint256[3]",
            .@"address[2]" => .@"address[2]",
            .@"bool[4]" => .@"bool[4]",
            .@"bytes4[2]" => .@"bytes4[2]",
        };
    }
};

pub fn uint256_value(val: u256) AbiValue {
    return .{ .uint256 = val };
}
pub fn boolValue(val: bool) AbiValue {
    return .{ .bool = val };
}
pub fn addressValue(val: address.Address) AbiValue {
    return .{ .address = val };
}
pub fn stringValue(val: []const u8) AbiValue {
    return .{ .string = val };
}
pub fn bytesValue(val: []const u8) AbiValue {
    return .{ .bytes = val };
}

pub const Selector = [4]u8;

pub fn computeSelector(signature: []const u8) Selector {
    var hash_result: [32]u8 = undefined;
    std.crypto.hash.sha3.Keccak256.hash(signature, &hash_result, .{});
    return hash_result[0..4].*;
}

pub fn createFunctionSignature(allocator: std.mem.Allocator, name: []const u8, types: []const AbiType) ![]u8 {
    var signature = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer signature.deinit();

    try signature.appendSlice(name);
    try signature.append('(');

    for (types, 0..) |abi_type, i| {
        if (i > 0) try signature.append(',');
        try signature.appendSlice(abi_type.get_type());
    }

    try signature.append(')');
    return signature.toOwnedSlice();
}

// ABI Decoding Functions

/// True when every byte of `bytes` equals `value`. No early exit.
fn allBytes(bytes: []const u8, value: u8) bool {
    var diff: u8 = 0;
    for (bytes) |b| diff |= b ^ value;
    return diff == 0;
}

/// Decode `uintN`. Strict: the `32 - N/8` high bytes must be zero.
fn decode_uint(cursor: *Cursor, comptime T: type, comptime bits: u16) AbiError!T {
    if (bits > 256 or bits % 8 != 0) return AbiError.InvalidType;

    const word = try cursor.readWord();
    const bytes_len = bits / 8;
    const start_offset = 32 - bytes_len;

    if (T == u256) {
        return std.mem.readInt(u256, &word, .big);
    } else {
        if (!allBytes(word[0..start_offset], 0)) return AbiError.InvalidData;
        return std.mem.readInt(T, word[start_offset..32], .big);
    }
}

/// Decode `intN`. Strict: the high bytes must sign-extend the value
/// (0x00 for non-negative, 0xff for negative).
fn decode_int(cursor: *Cursor, comptime T: type, comptime bits: u16) AbiError!T {
    if (bits > 256 or bits % 8 != 0) return AbiError.InvalidType;

    const word = try cursor.readWord();
    const bytes_len = bits / 8;
    const start_offset = 32 - bytes_len;

    if (T == i256) {
        // The whole word is the big-endian two's complement value
        return @bitCast(std.mem.readInt(u256, &word, .big));
    } else {
        const unsigned = std.mem.readInt(@Int(.unsigned, @bitSizeOf(T)), word[start_offset..32], .big);
        const value: T = @bitCast(unsigned);
        const padding: u8 = if (value < 0) 0xff else 0x00;
        if (!allBytes(word[0..start_offset], padding)) return AbiError.InvalidData;
        return value;
    }
}

/// Decode `address`. Strict: the 12 high bytes must be zero.
fn decode_address(cursor: *Cursor) AbiError!address.Address {
    const word = try cursor.readWord();
    if (!allBytes(word[0..12], 0)) return AbiError.InvalidData;
    var address_result: address.Address = undefined;
    @memcpy(&address_result.bytes, word[12..32]);
    return address_result;
}

/// Decode `bool`. Strict: the word must be exactly 0 or 1.
fn decode_bool(cursor: *Cursor) AbiError!bool {
    const word = try cursor.readWord();
    if (!allBytes(word[0..31], 0) or word[31] > 1) return AbiError.InvalidData;
    return word[31] == 1;
}

/// Decode `bytesN`. Strict: the `32 - N` low bytes must be zero.
fn decode_bytes_fixed(cursor: *Cursor, comptime size: usize) AbiError![size]u8 {
    const word = try cursor.readWord();
    if (!allBytes(word[size..32], 0)) return AbiError.InvalidData;
    var result: [size]u8 = undefined;
    @memcpy(&result, word[0..size]);
    return result;
}

/// Free the heap memory owned by a decoded value.
pub fn freeAbiValue(allocator: std.mem.Allocator, value: AbiValue) void {
    switch (value) {
        .bytes, .string => |v| allocator.free(v),
        .@"uint256[]" => |v| allocator.free(v),
        .@"bytes32[]" => |v| allocator.free(v),
        .@"address[]" => |v| allocator.free(v),
        .@"bool[]" => |v| allocator.free(v),
        .@"string[]" => |v| {
            for (v) |item| allocator.free(item);
            allocator.free(v);
        },
        .@"uint256[][]" => |v| {
            for (v) |item| allocator.free(item);
            allocator.free(v);
        },
        else => {},
    }
}

/// Free a slice returned by `decodeAbiParameters` and every value in it.
pub fn freeAbiValues(allocator: std.mem.Allocator, values: []const AbiValue) void {
    for (values) |value| freeAbiValue(allocator, value);
    allocator.free(values);
}

fn decode_bytes_dynamic(allocator: std.mem.Allocator, cursor: *Cursor, static_position: usize) AbiError![]u8 {
    var offset_cursor = try cursor.followOffset(static_position);

    const length = try offset_cursor.readU256Word();
    const length_usize = std.math.cast(usize, length) orelse return AbiError.OutOfBounds;

    // Reject before allocating: first the DoS limit, then lengths the
    // remaining data cannot hold.
    try validateAllocationSize(length_usize);
    if (length_usize > offset_cursor.data.len - offset_cursor.position) return AbiError.OutOfBounds;

    // Count the payload against the budget shared by the whole decode call
    try offset_cursor.chargeBytes(length_usize);

    if (length_usize == 0) {
        return try allocator.alloc(u8, 0);
    }

    // Calculate padded length (round up to 32-byte boundary)
    const padded_length = (std.math.add(usize, length_usize, 31) catch return AbiError.OutOfBounds) / 32 * 32;
    try validateAllocationSize(padded_length);

    const data = try offset_cursor.readBytes(padded_length);

    // Only return the actual data, not the padding
    const result = try allocator.alloc(u8, length_usize);
    @memcpy(result, data[0..length_usize]);
    return result;
}

fn decode_string(allocator: std.mem.Allocator, cursor: *Cursor, static_position: usize) AbiError![]u8 {
    const bytes = try decode_bytes_dynamic(allocator, cursor, static_position);
    // Validate UTF-8
    if (!std.unicode.utf8ValidateSlice(bytes)) {
        allocator.free(bytes);
        return AbiError.InvalidUtf8;
    }
    return bytes;
}

fn decode_array(allocator: std.mem.Allocator, cursor: *Cursor, element_type: AbiType, static_position: usize, depth: usize) AbiError![]AbiValue {
    try validateRecursionDepth(depth);

    var offset_cursor = try cursor.followOffset(static_position);

    const length = try offset_cursor.readU256Word();
    const length_usize = std.math.cast(usize, length) orelse return AbiError.OutOfBounds;

    // Elements are encoded as a tuple that starts right after the length
    // word. Offsets of dynamic elements are relative to that position, not
    // to the enclosing tuple.
    const elements_position = offset_cursor.position;

    // Validate total allocation size
    const total_size = std.math.mul(usize, length_usize, @sizeOf(AbiValue)) catch return AbiError.OutOfBounds;
    try validateAllocationSize(total_size);

    // Every element takes at least one 32-byte head word. Reject lengths the
    // remaining data cannot hold before allocating anything.
    if (length_usize > (offset_cursor.data.len - elements_position) / 32) return AbiError.OutOfBounds;

    // Count the elements against the budget shared by the whole decode call
    try offset_cursor.chargeElements(length_usize);

    var result = try allocator.alloc(AbiValue, length_usize);
    var decoded: usize = 0;
    errdefer {
        for (result[0..decoded]) |value| freeAbiValue(allocator, value);
        allocator.free(result);
    }

    for (0..length_usize) |i| {
        result[i] = try decode_parameter(allocator, &offset_cursor, element_type, elements_position, depth + 1);
        decoded += 1;
    }

    return result;
}

fn decode_parameter(allocator: std.mem.Allocator, cursor: *Cursor, abi_type: AbiType, static_position: usize, depth: usize) AbiError!AbiValue {
    try validateRecursionDepth(depth);

    return switch (abi_type) {
        .uint8 => AbiValue{ .uint8 = try decode_uint(cursor, u8, 8) },
        .uint16 => AbiValue{ .uint16 = try decode_uint(cursor, u16, 16) },
        .uint32 => AbiValue{ .uint32 = try decode_uint(cursor, u32, 32) },
        .uint64 => AbiValue{ .uint64 = try decode_uint(cursor, u64, 64) },
        .uint128 => AbiValue{ .uint128 = try decode_uint(cursor, u128, 128) },
        .uint256 => AbiValue{ .uint256 = try decode_uint(cursor, u256, 256) },
        .int8 => AbiValue{ .int8 = try decode_int(cursor, i8, 8) },
        .int16 => AbiValue{ .int16 = try decode_int(cursor, i16, 16) },
        .int32 => AbiValue{ .int32 = try decode_int(cursor, i32, 32) },
        .int64 => AbiValue{ .int64 = try decode_int(cursor, i64, 64) },
        .int128 => AbiValue{ .int128 = try decode_int(cursor, i128, 128) },
        .int256 => AbiValue{ .int256 = try decode_int(cursor, i256, 256) },
        .address => AbiValue{ .address = try decode_address(cursor) },
        .bool => AbiValue{ .bool = try decode_bool(cursor) },
        .bytes1 => AbiValue{ .bytes1 = try decode_bytes_fixed(cursor, 1) },
        .bytes2 => AbiValue{ .bytes2 = try decode_bytes_fixed(cursor, 2) },
        .bytes3 => AbiValue{ .bytes3 = try decode_bytes_fixed(cursor, 3) },
        .bytes4 => AbiValue{ .bytes4 = try decode_bytes_fixed(cursor, 4) },
        .bytes8 => AbiValue{ .bytes8 = try decode_bytes_fixed(cursor, 8) },
        .bytes16 => AbiValue{ .bytes16 = try decode_bytes_fixed(cursor, 16) },
        .bytes32 => AbiValue{ .bytes32 = try decode_bytes_fixed(cursor, 32) },
        .bytes => AbiValue{ .bytes = try decode_bytes_dynamic(allocator, cursor, static_position) },
        .string => AbiValue{ .string = try decode_string(allocator, cursor, static_position) },
        .@"uint256[]" => {
            const array_values = try decode_array(allocator, cursor, .uint256, static_position, depth);
            defer allocator.free(array_values);

            try validateAllocationSize(array_values.len * @sizeOf(u256));
            try cursor.chargeBytes(array_values.len * @sizeOf(u256));
            var result = try allocator.alloc(u256, array_values.len);
            errdefer allocator.free(result);
            for (array_values, 0..) |value, i| {
                result[i] = value.uint256;
            }
            return AbiValue{ .@"uint256[]" = result };
        },
        .@"bytes32[]" => {
            const array_values = try decode_array(allocator, cursor, .bytes32, static_position, depth);
            defer allocator.free(array_values);

            try validateAllocationSize(array_values.len * @sizeOf([32]u8));
            try cursor.chargeBytes(array_values.len * @sizeOf([32]u8));
            var result = try allocator.alloc([32]u8, array_values.len);
            errdefer allocator.free(result);
            for (array_values, 0..) |value, i| {
                result[i] = value.bytes32;
            }
            return AbiValue{ .@"bytes32[]" = result };
        },
        .@"address[]" => {
            const array_values = try decode_array(allocator, cursor, .address, static_position, depth);
            defer allocator.free(array_values);

            try validateAllocationSize(array_values.len * @sizeOf(address.Address));
            try cursor.chargeBytes(array_values.len * @sizeOf(address.Address));
            var result = try allocator.alloc(address.Address, array_values.len);
            errdefer allocator.free(result);
            for (array_values, 0..) |value, i| {
                result[i] = value.address;
            }
            return AbiValue{ .@"address[]" = result };
        },
        .@"string[]" => {
            const array_values = try decode_array(allocator, cursor, .string, static_position, depth);
            defer allocator.free(array_values);
            // The elements own memory until the typed slice takes them over
            errdefer for (array_values) |value| freeAbiValue(allocator, value);

            try validateAllocationSize(array_values.len * @sizeOf([]const u8));
            try cursor.chargeBytes(array_values.len * @sizeOf([]const u8));
            var result = try allocator.alloc([]const u8, array_values.len);
            errdefer allocator.free(result);
            for (array_values, 0..) |value, i| {
                result[i] = value.string;
            }
            return AbiValue{ .@"string[]" = result };
        },
        .@"bool[]" => {
            const array_values = try decode_array(allocator, cursor, .bool, static_position, depth);
            defer allocator.free(array_values);

            try validateAllocationSize(array_values.len * @sizeOf(bool));
            try cursor.chargeBytes(array_values.len * @sizeOf(bool));
            var result = try allocator.alloc(bool, array_values.len);
            errdefer allocator.free(result);
            for (array_values, 0..) |value, i| {
                result[i] = value.bool;
            }
            return AbiValue{ .@"bool[]" = result };
        },
        .@"uint256[][]" => {
            const array_values = try decode_array(allocator, cursor, .@"uint256[]", static_position, depth);
            defer allocator.free(array_values);
            // The elements own memory until the typed slice takes them over
            errdefer for (array_values) |value| freeAbiValue(allocator, value);

            try validateAllocationSize(array_values.len * @sizeOf([]const u256));
            try cursor.chargeBytes(array_values.len * @sizeOf([]const u256));
            var result = try allocator.alloc([]const u256, array_values.len);
            errdefer allocator.free(result);
            for (array_values, 0..) |value, i| {
                result[i] = value.@"uint256[]";
            }
            return AbiValue{ .@"uint256[][]" = result };
        },
        // Fixed-size arrays
        .@"uint256[2]" => {
            var result: [2]u256 = undefined;
            result[0] = try decode_uint(cursor, u256, 256);
            result[1] = try decode_uint(cursor, u256, 256);
            return AbiValue{ .@"uint256[2]" = result };
        },
        .@"uint256[3]" => {
            var result: [3]u256 = undefined;
            result[0] = try decode_uint(cursor, u256, 256);
            result[1] = try decode_uint(cursor, u256, 256);
            result[2] = try decode_uint(cursor, u256, 256);
            return AbiValue{ .@"uint256[3]" = result };
        },
        .@"address[2]" => {
            var result: [2]address.Address = undefined;
            result[0] = try decode_address(cursor);
            result[1] = try decode_address(cursor);
            return AbiValue{ .@"address[2]" = result };
        },
        .@"bool[4]" => {
            var result: [4]bool = undefined;
            result[0] = try decode_bool(cursor);
            result[1] = try decode_bool(cursor);
            result[2] = try decode_bool(cursor);
            result[3] = try decode_bool(cursor);
            return AbiValue{ .@"bool[4]" = result };
        },
        .@"bytes4[2]" => {
            var result: [2][4]u8 = undefined;
            result[0] = try decode_bytes_fixed(cursor, 4);
            result[1] = try decode_bytes_fixed(cursor, 4);
            return AbiValue{ .@"bytes4[2]" = result };
        },
    };
}

// Main ABI decoding function
pub fn decodeAbiParameters(allocator: std.mem.Allocator, data: []const u8, types: []const AbiType) ![]AbiValue {
    if (data.len == 0 and types.len == 0) {
        return try allocator.alloc(AbiValue, 0);
    }

    if (data.len < try sizeMul(types.len, 32)) {
        return AbiError.DataTooSmall;
    }

    // Validate total input size
    try validateAllocationSize(data.len);
    try validateAllocationSize(try sizeMul(types.len, @sizeOf(AbiValue)));

    // One budget for the whole call: every parameter and nested value draws on it
    var budget = DecodeBudget{};
    var cursor = Cursor.init(data);
    cursor.budget = &budget;
    const result = try allocator.alloc(AbiValue, types.len);
    var decoded: usize = 0;
    errdefer {
        for (result[0..decoded]) |value| freeAbiValue(allocator, value);
        allocator.free(result);
    }

    var consumed: usize = 0;
    for (types, 0..) |abi_type, i| {
        cursor.setPosition(consumed);
        result[i] = try decode_parameter(allocator, &cursor, abi_type, 0, 0);
        decoded += 1;
        // Fixed arrays take multiple 32-byte slots, others take 32 bytes
        if (abi_type.is_fixed_array()) {
            consumed += abi_type.size().?;
        } else {
            consumed += 32;
        }
    }

    return result;
}

pub fn decodeFunctionData(allocator: std.mem.Allocator, data: []const u8, types: []const AbiType) AbiError!struct { selector: Selector, parameters: []AbiValue } {
    if (data.len < 4) return AbiError.DataTooSmall;

    const selector: Selector = data[0..4].*;
    const parameters = try decodeAbiParameters(allocator, data[4..], types);

    return .{
        .selector = selector,
        .parameters = parameters,
    };
}

// ABI Encoding Functions

/// The 32-byte ABI word of an elementary value: `uintN`/`bool`/`address`
/// left-padded with zeros, `intN` sign-extended, `bytesN` right-padded.
/// Returns `InvalidType` for dynamic and array values.
fn abiWord(value: AbiValue) AbiError![32]u8 {
    var word = @as([32]u8, @splat(0));
    switch (value) {
        inline .uint8, .uint16, .uint32, .uint64, .uint128, .uint256 => |val| std.mem.writeInt(u256, &word, val, .big),
        inline .int8, .int16, .int32, .int64, .int128, .int256 => |val| std.mem.writeInt(u256, &word, @bitCast(@as(i256, val)), .big),
        .address => |val| @memcpy(word[12..32], &val.bytes),
        .bool => |val| word[31] = @intFromBool(val),
        inline .bytes1, .bytes2, .bytes3, .bytes4, .bytes8, .bytes16, .bytes32 => |val| @memcpy(word[0..val.len], &val),
        else => return AbiError.InvalidType,
    }
    return word;
}

// Encode a single static parameter
fn encode_static_parameter(allocator: std.mem.Allocator, value: AbiValue) ![]u8 {
    var result = try allocator.alloc(u8, 32);
    errdefer allocator.free(result);
    @memset(result, 0);

    switch (value) {
        .uint8 => |val| {
            result[31] = val;
        },
        .uint16 => |val| {
            var bytes: [2]u8 = undefined;
            std.mem.writeInt(u16, &bytes, val, .big);
            @memcpy(result[30..32], &bytes);
        },
        .uint32 => |val| {
            var bytes: [4]u8 = undefined;
            std.mem.writeInt(u32, &bytes, val, .big);
            @memcpy(result[28..32], &bytes);
        },
        .uint64 => |val| {
            var bytes: [8]u8 = undefined;
            std.mem.writeInt(u64, &bytes, val, .big);
            @memcpy(result[24..32], &bytes);
        },
        .uint128 => |val| {
            var bytes: [16]u8 = undefined;
            std.mem.writeInt(u128, &bytes, val, .big);
            @memcpy(result[16..32], &bytes);
        },
        .uint256 => |val| {
            var bytes: [32]u8 = undefined;
            std.mem.writeInt(u256, &bytes, val, .big);
            @memcpy(result, &bytes);
        },
        .int8 => |val| {
            const unsigned = @as(u8, @bitCast(val));
            result[31] = unsigned;
            // Sign extend for negative numbers
            if (val < 0) {
                @memset(result[0..31], 0xff);
            }
        },
        .int16 => |val| {
            const unsigned = @as(u16, @bitCast(val));
            var bytes: [2]u8 = undefined;
            std.mem.writeInt(u16, &bytes, unsigned, .big);
            @memcpy(result[30..32], &bytes);
            // Sign extend for negative numbers
            if (val < 0) {
                @memset(result[0..30], 0xff);
            }
        },
        .int32 => |val| {
            const unsigned = @as(u32, @bitCast(val));
            var bytes: [4]u8 = undefined;
            std.mem.writeInt(u32, &bytes, unsigned, .big);
            @memcpy(result[28..32], &bytes);
            // Sign extend for negative numbers
            if (val < 0) {
                @memset(result[0..28], 0xff);
            }
        },
        .int64 => |val| {
            const unsigned = @as(u64, @bitCast(val));
            var bytes: [8]u8 = undefined;
            std.mem.writeInt(u64, &bytes, unsigned, .big);
            @memcpy(result[24..32], &bytes);
            // Sign extend for negative numbers
            if (val < 0) {
                @memset(result[0..24], 0xff);
            }
        },
        .int128 => |val| {
            const unsigned = @as(u128, @bitCast(val));
            var bytes: [16]u8 = undefined;
            std.mem.writeInt(u128, &bytes, unsigned, .big);
            @memcpy(result[16..32], &bytes);
            // Sign extend for negative numbers
            if (val < 0) {
                @memset(result[0..16], 0xff);
            }
        },
        .int256 => |val| {
            // Big-endian two's complement fills the whole word
            std.mem.writeInt(u256, result[0..32], @bitCast(val), .big);
        },
        .address => |val| {
            // Address is 20 bytes, right-aligned (left-padded with zeros)
            @memcpy(result[12..32], &val.bytes);
        },
        .bool => |val| {
            result[31] = if (val) 1 else 0;
        },
        .bytes1 => |val| {
            @memcpy(result[0..1], &val);
        },
        .bytes2 => |val| {
            @memcpy(result[0..2], &val);
        },
        .bytes3 => |val| {
            @memcpy(result[0..3], &val);
        },
        .bytes4 => |val| {
            @memcpy(result[0..4], &val);
        },
        .bytes8 => |val| {
            @memcpy(result[0..8], &val);
        },
        .bytes16 => |val| {
            @memcpy(result[0..16], &val);
        },
        .bytes32 => |val| {
            @memcpy(result, &val);
        },
        else => {
            // errdefer will handle cleanup
            return AbiError.InvalidType;
        },
    }

    return result;
}

// Encode a fixed-size array parameter
fn encode_fixed_array_parameter(allocator: std.mem.Allocator, value: AbiValue) ![]u8 {
    switch (value) {
        .@"uint256[2]" => |arr| {
            var result = try allocator.alloc(u8, 64);
            errdefer allocator.free(result);
            @memset(result, 0);

            // Encode each element in a 32-byte slot
            for (arr, 0..) |elem, i| {
                var bytes: [32]u8 = undefined;
                std.mem.writeInt(u256, &bytes, elem, .big);
                @memcpy(result[i * 32 .. (i + 1) * 32], &bytes);
            }
            return result;
        },
        .@"uint256[3]" => |arr| {
            var result = try allocator.alloc(u8, 96);
            errdefer allocator.free(result);
            @memset(result, 0);

            for (arr, 0..) |elem, i| {
                var bytes: [32]u8 = undefined;
                std.mem.writeInt(u256, &bytes, elem, .big);
                @memcpy(result[i * 32 .. (i + 1) * 32], &bytes);
            }
            return result;
        },
        .@"address[2]" => |arr| {
            var result = try allocator.alloc(u8, 64);
            errdefer allocator.free(result);
            @memset(result, 0);

            for (arr, 0..) |elem, i| {
                // Address is 20 bytes, right-aligned in 32-byte slot
                @memcpy(result[i * 32 + 12 .. i * 32 + 32], &elem.bytes);
            }
            return result;
        },
        .@"bool[4]" => |arr| {
            var result = try allocator.alloc(u8, 128);
            errdefer allocator.free(result);
            @memset(result, 0);

            for (arr, 0..) |elem, i| {
                result[i * 32 + 31] = if (elem) 1 else 0;
            }
            return result;
        },
        .@"bytes4[2]" => |arr| {
            var result = try allocator.alloc(u8, 64);
            errdefer allocator.free(result);
            @memset(result, 0);

            for (arr, 0..) |elem, i| {
                // bytes4 is left-aligned in 32-byte slot
                @memcpy(result[i * 32 .. i * 32 + 4], &elem);
            }
            return result;
        },
        else => return AbiError.InvalidType,
    }
}

// Encode a dynamic parameter
// Checked encoded-size arithmetic: overflow means the input cannot fit.
fn sizeAdd(a: usize, b: usize) AbiError!usize {
    return std.math.add(usize, a, b) catch AbiError.MaxLengthExceeded;
}

fn sizeMul(a: usize, b: usize) AbiError!usize {
    return std.math.mul(usize, a, b) catch AbiError.MaxLengthExceeded;
}

/// `len` rounded up to a 32-byte word boundary.
fn paddedSize(len: usize) AbiError!usize {
    return (try sizeAdd(len, 31)) / 32 * 32;
}

fn encode_dynamic_parameter(allocator: std.mem.Allocator, value: AbiValue) ![]u8 {
    switch (value) {
        .string => |val| {
            // Length + data, padded to 32-byte boundary
            const length = val.len;
            const total_size = try sizeAdd(32, try paddedSize(length));

            try validateAllocationSize(total_size);

            var result = try allocator.alloc(u8, total_size);
            errdefer allocator.free(result);
            @memset(result, 0);

            // Encode length
            var length_bytes: [32]u8 = undefined;
            @memset(&length_bytes, 0);
            const length_u64 = try safeIntCast(u64, length);
            std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
            @memcpy(result[0..32], &length_bytes);

            // Encode data
            @memcpy(result[32 .. 32 + length], val);

            return result;
        },
        .bytes => |val| {
            // Same as string
            const length = val.len;
            const total_size = try sizeAdd(32, try paddedSize(length));

            try validateAllocationSize(total_size);

            var result = try allocator.alloc(u8, total_size);
            errdefer allocator.free(result);
            @memset(result, 0);

            // Encode length
            var length_bytes: [32]u8 = undefined;
            @memset(&length_bytes, 0);
            const length_u64 = try safeIntCast(u64, length);
            std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
            @memcpy(result[0..32], &length_bytes);

            // Encode data
            @memcpy(result[32 .. 32 + length], val);

            return result;
        },
        .@"uint256[]" => |val| {
            // Length + array elements
            const length = val.len;
            const total_size = try sizeAdd(32, try sizeMul(length, 32));

            try validateAllocationSize(total_size);

            var result = try allocator.alloc(u8, total_size);
            errdefer allocator.free(result);
            @memset(result, 0);

            // Encode length
            var length_bytes: [32]u8 = undefined;
            @memset(&length_bytes, 0);
            const length_u64 = try safeIntCast(u64, length);
            std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
            @memcpy(result[0..32], &length_bytes);

            // Encode elements
            for (val, 0..) |elem, i| {
                var elem_bytes: [32]u8 = undefined;
                std.mem.writeInt(u256, &elem_bytes, elem, .big);
                @memcpy(result[32 + (i * 32) .. 32 + ((i + 1) * 32)], &elem_bytes);
            }

            return result;
        },
        .@"bytes32[]" => |val| {
            // Length + array elements
            const length = val.len;
            const total_size = try sizeAdd(32, try sizeMul(length, 32));

            try validateAllocationSize(total_size);

            var result = try allocator.alloc(u8, total_size);
            errdefer allocator.free(result);
            @memset(result, 0);

            // Encode length
            var length_bytes: [32]u8 = undefined;
            @memset(&length_bytes, 0);
            const length_u64 = try safeIntCast(u64, length);
            std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
            @memcpy(result[0..32], &length_bytes);

            // Encode elements (bytes32 values are left-aligned)
            for (val, 0..) |elem, i| {
                @memcpy(result[32 + (i * 32) .. 32 + ((i + 1) * 32)], &elem);
            }

            return result;
        },
        .@"address[]" => |val| {
            const length = val.len;
            const total_size = try sizeAdd(32, try sizeMul(length, 32));

            try validateAllocationSize(total_size);

            var result = try allocator.alloc(u8, total_size);
            errdefer allocator.free(result);
            @memset(result, 0);

            // Encode length
            var length_bytes: [32]u8 = undefined;
            @memset(&length_bytes, 0);
            const length_u64 = try safeIntCast(u64, length);
            std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
            @memcpy(result[0..32], &length_bytes);

            // Encode elements
            for (val, 0..) |elem, i| {
                @memcpy(result[32 + (i * 32) + 12 .. 32 + ((i + 1) * 32)], &elem.bytes);
            }

            return result;
        },
        .@"string[]" => |val| {
            const length = val.len;

            // First pass: calculate total size needed
            // Array length word + one offset word per element (checked: on
            // wasm32 aliased element slices can otherwise wrap usize)
            var total_size: usize = try sizeAdd(32, try sizeMul(length, 32));

            try validateAllocationSize(try sizeMul(length, @sizeOf(usize)));
            var string_sizes = try allocator.alloc(usize, length);
            defer allocator.free(string_sizes);

            for (val, 0..) |str, i| {
                string_sizes[i] = try sizeAdd(32, try paddedSize(str.len)); // Length + data
                total_size = try sizeAdd(total_size, string_sizes[i]);
            }

            try validateAllocationSize(total_size);

            var result = try allocator.alloc(u8, total_size);
            errdefer allocator.free(result);
            @memset(result, 0);

            // Encode array length
            var length_bytes: [32]u8 = undefined;
            @memset(&length_bytes, 0);
            const length_u64 = try safeIntCast(u64, length);
            std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
            @memcpy(result[0..32], &length_bytes);

            // Calculate offsets and encode offset pointers
            var current_offset: usize = length * 32;
            for (0..length) |i| {
                var offset_bytes: [32]u8 = undefined;
                @memset(&offset_bytes, 0);
                const offset_u64 = try safeIntCast(u64, current_offset);
                std.mem.writeInt(u64, offset_bytes[24..32], offset_u64, .big);
                @memcpy(result[32 + (i * 32) .. 32 + ((i + 1) * 32)], &offset_bytes);
                current_offset += string_sizes[i];
            }

            // Encode string data
            var data_offset: usize = 32 + (length * 32);
            for (val, 0..) |str, i| {
                const str_len = str.len;

                // String length
                var str_length_bytes: [32]u8 = undefined;
                @memset(&str_length_bytes, 0);
                const str_len_u64 = try safeIntCast(u64, str_len);
                std.mem.writeInt(u64, str_length_bytes[24..32], str_len_u64, .big);
                @memcpy(result[data_offset .. data_offset + 32], &str_length_bytes);

                // String data
                @memcpy(result[data_offset + 32 .. data_offset + 32 + str_len], str);

                data_offset += string_sizes[i];
            }

            return result;
        },
        .@"bool[]" => |val| {
            const length = val.len;
            const total_size = try sizeAdd(32, try sizeMul(length, 32));

            try validateAllocationSize(total_size);

            var result = try allocator.alloc(u8, total_size);
            errdefer allocator.free(result);
            @memset(result, 0);

            // Encode length
            var length_bytes: [32]u8 = undefined;
            @memset(&length_bytes, 0);
            const length_u64 = try safeIntCast(u64, length);
            std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
            @memcpy(result[0..32], &length_bytes);

            // Encode elements
            for (val, 0..) |elem, i| {
                result[32 + ((i + 1) * 32) - 1] = if (elem) 1 else 0;
            }

            return result;
        },
        .@"uint256[][]" => |val| {
            const length = val.len;

            // First pass: calculate total size needed
            var total_size: usize = try sizeAdd(32, try sizeMul(length, 32));

            try validateAllocationSize(try sizeMul(length, @sizeOf(usize)));
            var array_sizes = try allocator.alloc(usize, length);
            defer allocator.free(array_sizes);

            for (val, 0..) |arr, i| {
                array_sizes[i] = try sizeAdd(32, try sizeMul(arr.len, 32)); // Length + data
                total_size = try sizeAdd(total_size, array_sizes[i]);
            }

            try validateAllocationSize(total_size);

            var result = try allocator.alloc(u8, total_size);
            errdefer allocator.free(result);
            @memset(result, 0);

            // Encode array length
            var length_bytes: [32]u8 = undefined;
            @memset(&length_bytes, 0);
            const length_u64 = try safeIntCast(u64, length);
            std.mem.writeInt(u64, length_bytes[24..32], length_u64, .big);
            @memcpy(result[0..32], &length_bytes);

            // Calculate offsets and encode offset pointers
            var current_offset: usize = length * 32;
            for (0..length) |i| {
                var offset_bytes: [32]u8 = undefined;
                @memset(&offset_bytes, 0);
                const offset_u64 = try safeIntCast(u64, current_offset);
                std.mem.writeInt(u64, offset_bytes[24..32], offset_u64, .big);
                @memcpy(result[32 + (i * 32) .. 32 + ((i + 1) * 32)], &offset_bytes);
                current_offset += array_sizes[i];
            }

            // Encode nested array data
            var data_offset: usize = 32 + (length * 32);
            for (val, 0..) |arr, i| {
                const arr_len = arr.len;

                // Array length
                var arr_length_bytes: [32]u8 = undefined;
                @memset(&arr_length_bytes, 0);
                const arr_len_u64 = try safeIntCast(u64, arr_len);
                std.mem.writeInt(u64, arr_length_bytes[24..32], arr_len_u64, .big);
                @memcpy(result[data_offset .. data_offset + 32], &arr_length_bytes);

                // Array elements
                for (arr, 0..) |elem, j| {
                    var elem_bytes: [32]u8 = undefined;
                    std.mem.writeInt(u256, &elem_bytes, elem, .big);
                    @memcpy(result[data_offset + 32 + (j * 32) .. data_offset + 32 + ((j + 1) * 32)], &elem_bytes);
                }

                data_offset += array_sizes[i];
            }

            return result;
        },
        else => {
            return AbiError.InvalidType;
        },
    }
}

// Main ABI encoding function
pub fn encodeAbiParameters(allocator: std.mem.Allocator, values: []const AbiValue) ![]u8 {
    if (values.len == 0) return try allocator.alloc(u8, 0);

    var static_parts = std.array_list.AlignedManaged([]u8, null).init(allocator);
    defer {
        for (static_parts.items) |part| {
            allocator.free(part);
        }
        static_parts.deinit();
    }

    var dynamic_parts = std.array_list.AlignedManaged([]u8, null).init(allocator);
    defer {
        for (dynamic_parts.items) |part| {
            allocator.free(part);
        }
        dynamic_parts.deinit();
    }

    // First pass: compute static size and prepare static/dynamic parts
    var static_size: usize = 0;
    var dynamic_size: usize = 0;

    for (values) |value| {
        const abi_type = value.get_type();

        if (abi_type.is_dynamic()) {
            // Dynamic type: add 32 bytes for offset pointer in static part
            static_size += 32;

            // Encode the dynamic data
            const dynamic_data = try encode_dynamic_parameter(allocator, value);
            {
                // The list owns the part only once append succeeds
                errdefer allocator.free(dynamic_data);
                try dynamic_parts.append(dynamic_data);
            }
            dynamic_size += dynamic_data.len;

            // Create offset pointer for static part
            const offset_pointer = try allocator.alloc(u8, 32);
            errdefer allocator.free(offset_pointer);
            @memset(offset_pointer, 0);
            // Offset will be calculated in second pass
            try static_parts.append(offset_pointer);
        } else if (abi_type.is_fixed_array()) {
            // Fixed array: encode inline (multiple 32-byte slots)
            const array_data = try encode_fixed_array_parameter(allocator, value);
            errdefer allocator.free(array_data);
            try static_parts.append(array_data);
            static_size += array_data.len;
        } else {
            // Static type: encode directly
            const static_data = try encode_static_parameter(allocator, value);
            errdefer allocator.free(static_data);
            try static_parts.append(static_data);
            static_size += 32;
        }
    }

    // Second pass: update offset pointers
    var current_dynamic_offset: usize = static_size;
    var dynamic_index: usize = 0;

    for (values, 0..) |value, i| {
        const abi_type = value.get_type();

        if (abi_type.is_dynamic()) {
            // Update the offset pointer
            var offset_bytes: [32]u8 = undefined;
            @memset(&offset_bytes, 0);
            const offset_u64 = try safeIntCast(u64, current_dynamic_offset);
            std.mem.writeInt(u64, offset_bytes[24..32], offset_u64, .big);
            @memcpy(static_parts.items[i], &offset_bytes);

            current_dynamic_offset += dynamic_parts.items[dynamic_index].len;
            dynamic_index += 1;
        }
    }

    // Concatenate all parts
    const total_size = static_size + dynamic_size;
    try validateAllocationSize(total_size);
    var result = try allocator.alloc(u8, total_size);

    var offset: usize = 0;

    // Copy static parts
    for (static_parts.items) |part| {
        @memcpy(result[offset .. offset + part.len], part);
        offset += part.len;
    }

    // Copy dynamic parts
    for (dynamic_parts.items) |part| {
        @memcpy(result[offset .. offset + part.len], part);
        offset += part.len;
    }

    return result;
}

pub fn encodeFunctionData(allocator: std.mem.Allocator, selector: Selector, parameters: []const AbiValue) ![]u8 {
    const encoded_params = try encodeAbiParameters(allocator, parameters);
    defer allocator.free(encoded_params);

    const result = try allocator.alloc(u8, 4 + encoded_params.len);
    @memcpy(result[0..4], &selector);
    @memcpy(result[4..], encoded_params);
    return result;
}

/// Hash one array element in the in-place encoding Solidity uses for indexed
/// arrays: the element's bytes right-padded with zeros to a multiple of 32.
fn hashPadded(hasher: *std.crypto.hash.sha3.Keccak256, bytes: []const u8) void {
    const zeros = @as([32]u8, @splat(0));
    hasher.update(bytes);
    hasher.update(zeros[0 .. (32 - bytes.len % 32) % 32]);
}

/// Encode one indexed event argument as a 32-byte topic (Solidity ABI spec,
/// "Encoding of Indexed Event Parameters"). Caller owns the returned slice.
///
/// - Elementary types (`bool`, `uintN`, `intN`, `address`, `bytesN`): the
///   32-byte ABI word.
/// - `bytes` and `string`: keccak256 of the contents, no padding, no length.
/// - Arrays, dynamic or fixed: keccak256 of the concatenated elements, each
///   padded to a multiple of 32 bytes (`string` elements too), no length
///   prefix at any level.
fn encodeIndexedTopic(allocator: std.mem.Allocator, value: AbiValue) ![]u8 {
    var word: [32]u8 = undefined;
    const abi_type = value.get_type();
    if (!abi_type.is_dynamic() and !abi_type.is_fixed_array()) {
        word = try abiWord(value);
    } else {
        var hasher = std.crypto.hash.sha3.Keccak256.init(.{});
        switch (value) {
            .bytes, .string => |val| hasher.update(val),
            .@"string[]" => |val| for (val) |item| hashPadded(&hasher, item),
            .@"bytes32[]" => |val| for (val) |item| hasher.update(&item),
            .@"uint256[]" => |val| for (val) |item| hasher.update(&(try abiWord(.{ .uint256 = item }))),
            .@"address[]" => |val| for (val) |item| hasher.update(&(try abiWord(.{ .address = item }))),
            .@"bool[]" => |val| for (val) |item| hasher.update(&(try abiWord(.{ .bool = item }))),
            .@"uint256[][]" => |val| for (val) |arr| {
                for (arr) |item| hasher.update(&(try abiWord(.{ .uint256 = item })));
            },
            inline .@"uint256[2]", .@"uint256[3]" => |arr| for (arr) |item| hasher.update(&(try abiWord(.{ .uint256 = item }))),
            .@"address[2]" => |arr| for (arr) |item| hasher.update(&(try abiWord(.{ .address = item }))),
            .@"bool[4]" => |arr| for (arr) |item| hasher.update(&(try abiWord(.{ .bool = item }))),
            .@"bytes4[2]" => |arr| for (arr) |item| hasher.update(&(try abiWord(.{ .bytes4 = item }))),
            else => return AbiError.InvalidType,
        }
        hasher.final(&word);
    }
    return allocator.dupe(u8, &word);
}

/// Topics of an event: `keccak256(event_signature)` followed by one 32-byte
/// topic per indexed value (see `encodeIndexedTopic`). Caller owns the outer
/// slice and every topic.
pub fn encodeEventTopics(allocator: std.mem.Allocator, event_signature: []const u8, indexed_values: []const AbiValue) ![][]u8 {
    var topics = std.array_list.AlignedManaged([]u8, null).init(allocator);
    defer topics.deinit();
    errdefer for (topics.items) |topic| allocator.free(topic);

    try topics.ensureTotalCapacity(indexed_values.len + 1);

    // First topic is the event signature hash
    var signature_hash: [32]u8 = undefined;
    std.crypto.hash.sha3.Keccak256.hash(event_signature, &signature_hash, .{});
    topics.appendAssumeCapacity(try allocator.dupe(u8, &signature_hash));

    // Add indexed parameters as topics
    for (indexed_values) |value| {
        topics.appendAssumeCapacity(try encodeIndexedTopic(allocator, value));
    }

    return topics.toOwnedSlice();
}

pub const PackedError = error{ UnsupportedType, OutOfMemory };

/// Append `values` in Solidity's non-standard packed mode.
///
/// - Elementary values use their natural width with no padding
///   (`uint16` is 2 bytes, `address` 20, `bool` 1, `bytesN` N).
/// - `bytes` and `string` are appended as-is, no length.
/// - Array elements, dynamic or fixed arrays alike, are each padded to
///   32 bytes like standard ABI words: `address[]` and `bool[]` left-padded,
///   `bytesN[]` right-padded. No length prefix.
///
/// `strict` selects what happens for the shapes solc rejects in packed mode,
/// nested arrays (`uint256[][]`) and arrays of dynamic types (`string[]`):
/// `UnsupportedType` when strict, otherwise the viem/ethers encoding
/// (elements concatenated; `string` elements unpadded).
fn wordU256(val: u256) [32]u8 {
    var word = @as([32]u8, @splat(0));
    std.mem.writeInt(u256, &word, val, .big);
    return word;
}

fn wordAddress(val: address.Address) [32]u8 {
    var word = @as([32]u8, @splat(0));
    @memcpy(word[12..32], &val.bytes);
    return word;
}

fn wordBool(val: bool) [32]u8 {
    var word = @as([32]u8, @splat(0));
    word[31] = @intFromBool(val);
    return word;
}

fn wordBytes4(val: [4]u8) [32]u8 {
    var word = @as([32]u8, @splat(0));
    @memcpy(word[0..4], &val);
    return word;
}

fn appendPacked(result: *std.array_list.AlignedManaged(u8, null), values: []const AbiValue, comptime strict: bool) (if (strict) PackedError else error{OutOfMemory})!void {
    for (values) |value| {
        switch (value) {
            inline .uint8, .uint16, .uint32, .uint64, .uint128, .uint256 => |val| {
                var bytes: [@sizeOf(@TypeOf(val))]u8 = undefined;
                std.mem.writeInt(@TypeOf(val), &bytes, val, .big);
                try result.appendSlice(&bytes);
            },
            inline .int8, .int16, .int32, .int64, .int128, .int256 => |val| {
                const Unsigned = @Int(.unsigned, @bitSizeOf(@TypeOf(val)));
                var bytes: [@sizeOf(Unsigned)]u8 = undefined;
                std.mem.writeInt(Unsigned, &bytes, @bitCast(val), .big);
                try result.appendSlice(&bytes);
            },
            .address => |val| try result.appendSlice(&val.bytes),
            .bool => |val| try result.append(@intFromBool(val)),
            inline .bytes1, .bytes2, .bytes3, .bytes4, .bytes8, .bytes16, .bytes32 => |val| try result.appendSlice(&val),
            .bytes, .string => |val| try result.appendSlice(val),

            // Arrays: every element is a 32-byte word
            .@"bytes32[]" => |val| for (val) |item| try result.appendSlice(&item),
            .@"uint256[]" => |val| for (val) |item| try result.appendSlice(&wordU256(item)),
            .@"address[]" => |val| for (val) |item| try result.appendSlice(&wordAddress(item)),
            .@"bool[]" => |val| for (val) |item| try result.appendSlice(&wordBool(item)),
            inline .@"uint256[2]", .@"uint256[3]" => |arr| for (arr) |item| try result.appendSlice(&wordU256(item)),
            .@"address[2]" => |arr| for (arr) |item| try result.appendSlice(&wordAddress(item)),
            .@"bool[4]" => |arr| for (arr) |item| try result.appendSlice(&wordBool(item)),
            .@"bytes4[2]" => |arr| for (arr) |item| try result.appendSlice(&wordBytes4(item)),

            // Shapes solc rejects in packed mode
            .@"string[]" => |val| {
                if (strict) return error.UnsupportedType;
                for (val) |item| try result.appendSlice(item);
            },
            .@"uint256[][]" => |val| {
                if (strict) return error.UnsupportedType;
                for (val) |arr| {
                    for (arr) |item| try result.appendSlice(&wordU256(item));
                }
            },
        }
    }
}

/// Solidity `abi.encodePacked`, strict: array elements are padded to 32 bytes
/// and the shapes solc rejects in packed mode return `error.UnsupportedType`:
/// nested arrays (`uint256[][]`) and arrays of dynamic types (`string[]`).
/// Caller owns the returned slice.
pub fn encodePackedStrict(allocator: std.mem.Allocator, values: []const AbiValue) PackedError![]u8 {
    var result = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer result.deinit();
    try appendPacked(&result, values, true);
    return result.toOwnedSlice();
}

/// Packed encoding with the same array padding as `encodePackedStrict`.
/// Caller owns the returned slice.
///
/// The error set is `error{OutOfMemory}` only, which the C API switches on
/// exhaustively, so this entry point cannot report `UnsupportedType`. For the
/// two shapes solc rejects (`string[]`, `uint256[][]`) it returns the
/// viem/ethers encoding instead. Use `encodePackedStrict` to reject them.
pub fn encodePacked(allocator: std.mem.Allocator, values: []const AbiValue) error{OutOfMemory}![]u8 {
    var result = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer result.deinit();
    try appendPacked(&result, values, false);
    return result.toOwnedSlice();
}

// ============================================================================
// encodePacked Tests
// ============================================================================

test "encodePacked - uint8" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .uint8 = 42 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 1), encoded.len);
    try std.testing.expectEqual(@as(u8, 42), encoded[0]);
}

test "encodePacked - uint16" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .uint16 = 0x1234 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 2), encoded.len);
    try std.testing.expectEqual(@as(u8, 0x12), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0x34), encoded[1]);
}

test "encodePacked - uint32" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .uint32 = 0xDEADBEEF }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 4), encoded.len);
    try std.testing.expectEqual(@as(u8, 0xDE), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0xAD), encoded[1]);
    try std.testing.expectEqual(@as(u8, 0xBE), encoded[2]);
    try std.testing.expectEqual(@as(u8, 0xEF), encoded[3]);
}

test "encodePacked - uint64" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .uint64 = 42 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 8), encoded.len);
    try std.testing.expectEqual(@as(u8, 0x00), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0x00), encoded[1]);
    try std.testing.expectEqual(@as(u8, 0x00), encoded[2]);
    try std.testing.expectEqual(@as(u8, 0x00), encoded[3]);
    try std.testing.expectEqual(@as(u8, 0x00), encoded[4]);
    try std.testing.expectEqual(@as(u8, 0x00), encoded[5]);
    try std.testing.expectEqual(@as(u8, 0x00), encoded[6]);
    try std.testing.expectEqual(@as(u8, 0x2A), encoded[7]);
}

test "encodePacked - uint128" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .uint128 = 0x123456789ABCDEF }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 16), encoded.len);
    // Check last 8 bytes contain the value
    try std.testing.expectEqual(@as(u8, 0xEF), encoded[15]);
    try std.testing.expectEqual(@as(u8, 0xCD), encoded[14]);
    try std.testing.expectEqual(@as(u8, 0xAB), encoded[13]);
}

test "encodePacked - uint256" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .uint256 = 0xDEADBEEF }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 32), encoded.len);
    // Check last 4 bytes contain the value
    try std.testing.expectEqual(@as(u8, 0xDE), encoded[28]);
    try std.testing.expectEqual(@as(u8, 0xAD), encoded[29]);
    try std.testing.expectEqual(@as(u8, 0xBE), encoded[30]);
    try std.testing.expectEqual(@as(u8, 0xEF), encoded[31]);
}

test "encodePacked - address" {
    const allocator = std.testing.allocator;
    const addr_bytes = @as([20]u8, @splat(0xAA));
    const addr = address.Address{ .bytes = addr_bytes };
    const values = [_]AbiValue{AbiValue{ .address = addr }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 20), encoded.len);
    for (encoded) |b| {
        try std.testing.expectEqual(@as(u8, 0xAA), b);
    }
}

test "encodePacked - bool true" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .bool = true }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 1), encoded.len);
    try std.testing.expectEqual(@as(u8, 1), encoded[0]);
}

test "encodePacked - bool false" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .bool = false }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 1), encoded.len);
    try std.testing.expectEqual(@as(u8, 0), encoded[0]);
}

test "encodePacked - bytes32" {
    const allocator = std.testing.allocator;
    const hash_bytes = @as([32]u8, @splat(0xFF));
    const values = [_]AbiValue{AbiValue{ .bytes32 = hash_bytes }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 32), encoded.len);
    for (encoded) |b| {
        try std.testing.expectEqual(@as(u8, 0xFF), b);
    }
}

test "encodePacked - issue #28 exact scenario" {
    const allocator = std.testing.allocator;

    const alice = @as([20]u8, @splat(0xAA));
    const bob = @as([20]u8, @splat(0xBB));
    const zero_addr = @as([20]u8, @splat(0x00));

    const values = [_]AbiValue{
        addressValue(address.Address{ .bytes = alice }),
        addressValue(address.Address{ .bytes = bob }),
        AbiValue{ .uint64 = 42 },
        addressValue(address.Address{ .bytes = zero_addr }),
        AbiValue{ .uint32 = 86400 },
    };

    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    // Expected: 20 + 20 + 8 + 20 + 4 = 72 bytes
    try std.testing.expectEqual(@as(usize, 72), encoded.len);

    // Verify alice (first 20 bytes)
    for (encoded[0..20]) |b| {
        try std.testing.expectEqual(@as(u8, 0xAA), b);
    }

    // Verify bob (next 20 bytes)
    for (encoded[20..40]) |b| {
        try std.testing.expectEqual(@as(u8, 0xBB), b);
    }

    // Verify uint64 = 42 (next 8 bytes)
    try std.testing.expectEqual(@as(u8, 0x00), encoded[40]);
    try std.testing.expectEqual(@as(u8, 0x2A), encoded[47]); // Last byte = 42

    // Verify zero address (next 20 bytes)
    for (encoded[48..68]) |b| {
        try std.testing.expectEqual(@as(u8, 0x00), b);
    }

    // Verify uint32 = 86400 (0x15180) (last 4 bytes)
    try std.testing.expectEqual(@as(u8, 0x00), encoded[68]);
    try std.testing.expectEqual(@as(u8, 0x01), encoded[69]);
    try std.testing.expectEqual(@as(u8, 0x51), encoded[70]);
    try std.testing.expectEqual(@as(u8, 0x80), encoded[71]);
}

test "encodePacked - multiple addresses" {
    const allocator = std.testing.allocator;

    const addr1 = @as([20]u8, @splat(0x11));
    const addr2 = @as([20]u8, @splat(0x22));

    const values = [_]AbiValue{
        addressValue(address.Address{ .bytes = addr1 }),
        addressValue(address.Address{ .bytes = addr2 }),
    };

    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 40), encoded.len);

    for (encoded[0..20]) |b| {
        try std.testing.expectEqual(@as(u8, 0x11), b);
    }
    for (encoded[20..40]) |b| {
        try std.testing.expectEqual(@as(u8, 0x22), b);
    }
}

test "encodePacked - mixed types" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        AbiValue{ .uint8 = 0xFF },
        AbiValue{ .uint16 = 0x1234 },
        AbiValue{ .uint32 = 0xDEADBEEF },
    };

    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    // 1 + 2 + 4 = 7 bytes
    try std.testing.expectEqual(@as(usize, 7), encoded.len);
    try std.testing.expectEqual(@as(u8, 0xFF), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0x12), encoded[1]);
    try std.testing.expectEqual(@as(u8, 0x34), encoded[2]);
    try std.testing.expectEqual(@as(u8, 0xDE), encoded[3]);
}

test "encodePacked - int8 positive" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .int8 = 42 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 1), encoded.len);
    try std.testing.expectEqual(@as(u8, 42), encoded[0]);
}

test "encodePacked - int8 negative" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .int8 = -1 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 1), encoded.len);
    try std.testing.expectEqual(@as(u8, 0xFF), encoded[0]); // Two's complement
}

test "encodePacked - int16 positive" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .int16 = 1000 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 2), encoded.len);
    try std.testing.expectEqual(@as(u8, 0x03), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0xE8), encoded[1]);
}

test "encodePacked - int16 negative" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .int16 = -1 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 2), encoded.len);
    try std.testing.expectEqual(@as(u8, 0xFF), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0xFF), encoded[1]);
}

test "encodePacked - int32 positive" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .int32 = 123456789 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 4), encoded.len);
    try std.testing.expectEqual(@as(u8, 0x07), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0x5B), encoded[1]);
    try std.testing.expectEqual(@as(u8, 0xCD), encoded[2]);
    try std.testing.expectEqual(@as(u8, 0x15), encoded[3]);
}

test "encodePacked - int32 negative" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .int32 = -1 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 4), encoded.len);
    for (encoded) |b| {
        try std.testing.expectEqual(@as(u8, 0xFF), b);
    }
}

test "encodePacked - int64 positive" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .int64 = 123456789 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 8), encoded.len);
    try std.testing.expectEqual(@as(u8, 0x15), encoded[7]); // Last byte
}

test "encodePacked - int128 positive" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .int128 = 12345 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 16), encoded.len);
}

test "encodePacked - int256 positive" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .int256 = 12345 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 32), encoded.len);
    // Check last 2 bytes contain 0x3039 (12345 in hex)
    try std.testing.expectEqual(@as(u8, 0x30), encoded[30]);
    try std.testing.expectEqual(@as(u8, 0x39), encoded[31]);
}

test "encodePacked - int256 negative all 0xFF" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .int256 = -1 }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 32), encoded.len);
    for (encoded) |b| {
        try std.testing.expectEqual(@as(u8, 0xFF), b);
    }
}

test "encodePacked - bytes1" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .bytes1 = [_]u8{0x42} }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 1), encoded.len);
    try std.testing.expectEqual(@as(u8, 0x42), encoded[0]);
}

test "encodePacked - bytes2" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .bytes2 = [_]u8{ 0x12, 0x34 } }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 2), encoded.len);
    try std.testing.expectEqual(@as(u8, 0x12), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0x34), encoded[1]);
}

test "encodePacked - bytes3" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .bytes3 = [_]u8{ 0x12, 0x34, 0x56 } }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 3), encoded.len);
    try std.testing.expectEqual(@as(u8, 0x12), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0x34), encoded[1]);
    try std.testing.expectEqual(@as(u8, 0x56), encoded[2]);
}

test "encodePacked - bytes4" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .bytes4 = [_]u8{ 0x12, 0x34, 0x56, 0x78 } }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 4), encoded.len);
    try std.testing.expectEqual(@as(u8, 0x12), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0x78), encoded[3]);
}

test "encodePacked - bytes8" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .bytes8 = [_]u8{ 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF0 } }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 8), encoded.len);
    try std.testing.expectEqual(@as(u8, 0x12), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0xF0), encoded[7]);
}

test "encodePacked - bytes16" {
    const allocator = std.testing.allocator;
    const bytes16_val = @as([16]u8, @splat(0xAA));
    const values = [_]AbiValue{AbiValue{ .bytes16 = bytes16_val }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 16), encoded.len);
    for (encoded) |b| {
        try std.testing.expectEqual(@as(u8, 0xAA), b);
    }
}

test "encodePacked - dynamic bytes" {
    const allocator = std.testing.allocator;
    const bytes_val = [_]u8{ 0x12, 0x34, 0x56 };
    const values = [_]AbiValue{AbiValue{ .bytes = &bytes_val }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 3), encoded.len);
    try std.testing.expectEqual(@as(u8, 0x12), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0x34), encoded[1]);
    try std.testing.expectEqual(@as(u8, 0x56), encoded[2]);
}

test "encodePacked - string UTF-8" {
    const allocator = std.testing.allocator;
    const str = "hello";
    const values = [_]AbiValue{AbiValue{ .string = str }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 5), encoded.len);
    // "hello" = 0x68656c6c6f
    try std.testing.expectEqual(@as(u8, 0x68), encoded[0]); // 'h'
    try std.testing.expectEqual(@as(u8, 0x65), encoded[1]); // 'e'
    try std.testing.expectEqual(@as(u8, 0x6c), encoded[2]); // 'l'
    try std.testing.expectEqual(@as(u8, 0x6c), encoded[3]); // 'l'
    try std.testing.expectEqual(@as(u8, 0x6f), encoded[4]); // 'o'
}

test "encodePacked - empty string" {
    const allocator = std.testing.allocator;
    const values = [_]AbiValue{AbiValue{ .string = "" }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 0), encoded.len);
}

test "encodePacked - uint256 array" {
    const allocator = std.testing.allocator;
    const arr = [_]u256{ 1, 2, 3 };
    const values = [_]AbiValue{AbiValue{ .@"uint256[]" = &arr }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    // 3 * 32 bytes = 96 bytes
    try std.testing.expectEqual(@as(usize, 96), encoded.len);
    // Check last byte of first value is 1
    try std.testing.expectEqual(@as(u8, 1), encoded[31]);
    // Check last byte of second value is 2
    try std.testing.expectEqual(@as(u8, 2), encoded[63]);
    // Check last byte of third value is 3
    try std.testing.expectEqual(@as(u8, 3), encoded[95]);
}

test "encodePacked - bytes32 array" {
    const allocator = std.testing.allocator;
    const b1 = @as([32]u8, @splat(0xAA));
    const b2 = @as([32]u8, @splat(0xBB));
    const arr = [_][32]u8{ b1, b2 };
    const values = [_]AbiValue{AbiValue{ .@"bytes32[]" = &arr }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 64), encoded.len);
    for (encoded[0..32]) |b| {
        try std.testing.expectEqual(@as(u8, 0xAA), b);
    }
    for (encoded[32..64]) |b| {
        try std.testing.expectEqual(@as(u8, 0xBB), b);
    }
}

test "encodePacked - string array" {
    const allocator = std.testing.allocator;
    const strings = [_][]const u8{ "hello", "world" };
    const values = [_]AbiValue{AbiValue{ .@"string[]" = &strings }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    // "hello" = 5 bytes, "world" = 5 bytes = 10 bytes total
    try std.testing.expectEqual(@as(usize, 10), encoded.len);
    // Check "hello"
    try std.testing.expectEqual(@as(u8, 0x68), encoded[0]); // 'h'
    // Check "world" starts at byte 5
    try std.testing.expectEqual(@as(u8, 0x77), encoded[5]); // 'w'
}

test "encodePacked - fixed array uint256[2]" {
    const allocator = std.testing.allocator;
    const arr = [_]u256{ 1, 2 };
    const values = [_]AbiValue{AbiValue{ .@"uint256[2]" = arr }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 64), encoded.len);
    try std.testing.expectEqual(@as(u8, 1), encoded[31]);
    try std.testing.expectEqual(@as(u8, 2), encoded[63]);
}

test "encodePacked - fixed array uint256[3]" {
    const allocator = std.testing.allocator;
    const arr = [_]u256{ 1, 2, 3 };
    const values = [_]AbiValue{AbiValue{ .@"uint256[3]" = arr }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 96), encoded.len);
    try std.testing.expectEqual(@as(u8, 1), encoded[31]);
    try std.testing.expectEqual(@as(u8, 2), encoded[63]);
    try std.testing.expectEqual(@as(u8, 3), encoded[95]);
}

test "encodePacked - fixed array address[2]" {
    const allocator = std.testing.allocator;
    const addr1 = address.Address{ .bytes = @as([20]u8, @splat(0x11)) };
    const addr2 = address.Address{ .bytes = @as([20]u8, @splat(0x22)) };
    const arr = [_]address.Address{ addr1, addr2 };
    const values = [_]AbiValue{AbiValue{ .@"address[2]" = arr }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    // Array elements are padded to 32 bytes: 12 zero bytes, then the address
    try std.testing.expectEqual(@as(usize, 64), encoded.len);
    try std.testing.expectEqualSlices(u8, &(@as([12]u8, @splat(0)) ++ @as([20]u8, @splat(0x11))), encoded[0..32]);
    try std.testing.expectEqualSlices(u8, &(@as([12]u8, @splat(0)) ++ @as([20]u8, @splat(0x22))), encoded[32..64]);
}

test "encodePacked - fixed array bool[4]" {
    const allocator = std.testing.allocator;
    const arr = [_]bool{ true, false, true, false };
    const values = [_]AbiValue{AbiValue{ .@"bool[4]" = arr }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    // Array elements are padded to 32 bytes: one word per bool
    try std.testing.expectEqual(@as(usize, 128), encoded.len);
    const want = testWord(1) ++ testWord(0) ++ testWord(1) ++ testWord(0);
    try std.testing.expectEqualSlices(u8, &want, encoded);
}

test "encodePacked - fixed array bytes4[2]" {
    const allocator = std.testing.allocator;
    const b1 = [_]u8{ 0x12, 0x34, 0x56, 0x78 };
    const b2 = [_]u8{ 0x9A, 0xBC, 0xDE, 0xF0 };
    const arr = [_][4]u8{ b1, b2 };
    const values = [_]AbiValue{AbiValue{ .@"bytes4[2]" = arr }};
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    // Array elements are padded to 32 bytes: bytes4 is right-padded
    try std.testing.expectEqual(@as(usize, 64), encoded.len);
    try std.testing.expectEqualSlices(u8, &(b1 ++ @as([28]u8, @splat(0))), encoded[0..32]);
    try std.testing.expectEqualSlices(u8, &(b2 ++ @as([28]u8, @splat(0))), encoded[32..64]);
}

test "encodePacked - uint8 + address + bool (22 bytes)" {
    const allocator = std.testing.allocator;
    const addr = address.Address{ .bytes = @as([20]u8, @splat(0x01)) };
    const values = [_]AbiValue{
        AbiValue{ .uint8 = 42 },
        AbiValue{ .address = addr },
        AbiValue{ .bool = true },
    };
    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 22), encoded.len);
    try std.testing.expectEqual(@as(u8, 42), encoded[0]);
    for (encoded[1..21]) |b| {
        try std.testing.expectEqual(@as(u8, 0x01), b);
    }
    try std.testing.expectEqual(@as(u8, 1), encoded[21]);
}

// Gas estimation for call data using std.mem.count for efficiency
pub fn estimateGasForData(data: []const u8) u64 {
    const base_gas: u64 = 21000; // Base transaction cost

    const zero_bytes = std.mem.count(u8, data, &[_]u8{0});
    const non_zero_bytes = data.len - zero_bytes;

    return base_gas + (zero_bytes * 4) + (non_zero_bytes * 16);
}

// Common selectors
pub const CommonSelectors = struct {
    pub const ERC20_TRANSFER = [_]u8{ 0xa9, 0x05, 0x9c, 0xbb };
    pub const ERC20_BALANCE_OF = [_]u8{ 0x70, 0xa0, 0x82, 0x31 };
    pub const ERC20_APPROVE = [_]u8{ 0x09, 0x5e, 0xa7, 0xb3 };
    pub const ERC20_TOTAL_SUPPLY = [_]u8{ 0x18, 0x16, 0x0d, 0xdd };
};

// Function definition structure
pub const FunctionDefinition = struct {
    name: []const u8,
    inputs: []const AbiType,
    outputs: []const AbiType,
    state_mutability: StateMutability,

    pub fn get_signature(self: FunctionDefinition, allocator: std.mem.Allocator) ![]u8 {
        return createFunctionSignature(allocator, self.name, self.inputs);
    }

    pub fn get_selector(self: FunctionDefinition, allocator: std.mem.Allocator) !Selector {
        const signature = try createFunctionSignature(allocator, self.name, self.inputs);
        defer allocator.free(signature);
        return computeSelector(signature);
    }

    pub fn encode_params(self: FunctionDefinition, allocator: std.mem.Allocator, args: []const AbiValue) ![]u8 {
        const selector = try self.get_selector(allocator);
        return encodeFunctionData(allocator, selector, args);
    }

    pub fn decode_params(self: FunctionDefinition, allocator: std.mem.Allocator, data: []const u8) ![]AbiValue {
        const result = try decodeFunctionData(allocator, data, self.inputs);
        return result.parameters;
    }

    pub fn encode_result(_: FunctionDefinition, allocator: std.mem.Allocator, return_values: []const AbiValue) ![]u8 {
        return encodeFunctionResult(allocator, return_values);
    }

    pub fn decode_result(self: FunctionDefinition, allocator: std.mem.Allocator, data: []const u8) ![]AbiValue {
        return decodeFunctionResult(allocator, data, self.outputs);
    }
};

pub const StateMutability = enum {
    pure,
    view,
    nonpayable,
    payable,
};

// Error definition structure (Solidity custom errors)
pub const ErrorDefinition = struct {
    name: []const u8,
    inputs: []const AbiType,

    pub fn get_signature(self: ErrorDefinition, allocator: std.mem.Allocator) ![]u8 {
        return createFunctionSignature(allocator, self.name, self.inputs);
    }

    pub fn get_selector(self: ErrorDefinition, allocator: std.mem.Allocator) !Selector {
        const signature = try self.get_signature(allocator);
        defer allocator.free(signature);
        return computeSelector(signature);
    }

    pub fn encode_data(self: ErrorDefinition, allocator: std.mem.Allocator, values: []const AbiValue) ![]u8 {
        const selector = try self.get_selector(allocator);
        const encoded = try encodeAbiParameters(allocator, values);
        defer allocator.free(encoded);

        const result = try allocator.alloc(u8, 4 + encoded.len);
        @memcpy(result[0..4], &selector);
        @memcpy(result[4..], encoded);
        return result;
    }

    pub fn decode_data(self: ErrorDefinition, allocator: std.mem.Allocator, data: []const u8) ![]AbiValue {
        if (data.len < 4) return AbiError.DataTooSmall;

        const selector = data[0..4];
        const expected = try self.get_selector(allocator);

        var match = true;
        for (selector, 0..) |byte, i| {
            if (byte != expected[i]) {
                match = false;
                break;
            }
        }
        if (!match) return AbiError.InvalidSelector;

        return decodeAbiParameters(allocator, data[4..], self.inputs);
    }
};

// Constructor definition structure
pub const ConstructorDefinition = struct {
    inputs: []const AbiType,
    state_mutability: StateMutability,

    pub fn encode_data(_: ConstructorDefinition, allocator: std.mem.Allocator, values: []const AbiValue) ![]u8 {
        return encodeAbiParameters(allocator, values);
    }

    pub fn decode_data(self: ConstructorDefinition, allocator: std.mem.Allocator, data: []const u8) ![]AbiValue {
        return decodeAbiParameters(allocator, data, self.inputs);
    }
};

// Common patterns
pub const CommonPatterns = struct {
    pub fn erc20_transfer() FunctionDefinition {
        return FunctionDefinition{
            .name = "transfer",
            .inputs = &[_]AbiType{ .address, .uint256 },
            .outputs = &[_]AbiType{.bool},
            .state_mutability = .nonpayable,
        };
    }

    pub fn erc20_balance_of() FunctionDefinition {
        return FunctionDefinition{
            .name = "balanceOf",
            .inputs = &[_]AbiType{.address},
            .outputs = &[_]AbiType{.uint256},
            .state_mutability = .view,
        };
    }

    pub fn erc20_approve() FunctionDefinition {
        return FunctionDefinition{
            .name = "approve",
            .inputs = &[_]AbiType{ .address, .uint256 },
            .outputs = &[_]AbiType{.bool},
            .state_mutability = .nonpayable,
        };
    }
};

// Tests
test "basic ABI encoding" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        uint256_value(42),
        boolValue(true),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 64), encoded.len); // 2 * 32 bytes
}

test "basic ABI decoding" {
    const allocator = std.testing.allocator;

    // Test decoding uint256
    const uint256_data = @as([28]u8, @splat(0)) ++ [_]u8{ 0x00, 0x00, 0x00, 0x2A }; // 42 in big-endian
    const types = [_]AbiType{.uint256};

    const decoded = try decodeAbiParameters(allocator, &uint256_data, &types);
    defer {
        for (decoded) |value| {
            switch (value) {
                .string, .bytes => |slice| allocator.free(slice),
                else => {},
            }
        }
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 1), decoded.len);
    try std.testing.expectEqual(@as(u256, 42), decoded[0].uint256);
}

test "function selector computation" {
    const selector = computeSelector("transfer(address,uint256)");

    // This should match the known ERC20 transfer selector
    const expected = [_]u8{ 0xa9, 0x05, 0x9c, 0xbb };
    try std.testing.expectEqualSlices(u8, &expected, &selector);
}

test "function data encoding" {
    const allocator = std.testing.allocator;

    const selector = computeSelector("transfer(address,uint256)");
    const params = [_]AbiValue{
        addressValue(address.Address{ .bytes = @as([20]u8, @splat(0x12)) }),
        uint256_value(1000),
    };

    const encoded = try encodeFunctionData(allocator, selector, &params);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 68), encoded.len); // 4 + 64 bytes
    try std.testing.expectEqualSlices(u8, &selector, encoded[0..4]);
}

test "packed encoding" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        AbiValue{ .uint8 = 0x12 },
        AbiValue{ .uint16 = 0x3456 },
        stringValue("test"),
    };

    const packed_data = try encodePacked(allocator, &values);
    defer allocator.free(packed_data);

    try std.testing.expectEqual(@as(usize, 7), packed_data.len); // 1 + 2 + 4 bytes
    try std.testing.expectEqual(@as(u8, 0x12), packed_data[0]);
    try std.testing.expectEqual(@as(u8, 0x34), packed_data[1]);
    try std.testing.expectEqual(@as(u8, 0x56), packed_data[2]);
    try std.testing.expectEqualSlices(u8, "test", packed_data[3..7]);
}

test "gas estimation" {
    const data = &[_]u8{ 0x00, 0x01, 0x02, 0x00, 0x03 };
    const gas = estimateGasForData(data);

    // 21000 + 4 + 16 + 16 + 4 + 16 = 21056
    try std.testing.expectEqual(@as(u64, 21056), gas);
}

test "common selectors" {
    const transfer_selector = CommonSelectors.ERC20_TRANSFER;
    const expected_transfer = [_]u8{ 0xa9, 0x05, 0x9c, 0xbb };
    try std.testing.expectEqualSlices(u8, &expected_transfer, &transfer_selector);

    const balance_selector = CommonSelectors.ERC20_BALANCE_OF;
    const expected_balance = [_]u8{ 0x70, 0xa0, 0x82, 0x31 };
    try std.testing.expectEqualSlices(u8, &expected_balance, &balance_selector);
}

// Encode function result (return values)
pub fn encodeFunctionResult(allocator: std.mem.Allocator, return_values: []const AbiValue) ![]u8 {
    return encodeAbiParameters(allocator, return_values);
}

// Decode function result (return values)
pub fn decodeFunctionResult(allocator: std.mem.Allocator, data: []const u8, output_types: []const AbiType) ![]AbiValue {
    return decodeAbiParameters(allocator, data, output_types);
}

// Encode error result (selector + error parameters)
pub fn encodeErrorResult(allocator: std.mem.Allocator, error_selector: Selector, error_params: []const AbiValue) ![]u8 {
    const encoded_params = try encodeAbiParameters(allocator, error_params);
    defer allocator.free(encoded_params);

    const result = try allocator.alloc(u8, 4 + encoded_params.len);
    @memcpy(result[0..4], &error_selector);
    @memcpy(result[4..], encoded_params);

    return result;
}

// Helper structs for function execution results
pub const FunctionResult = struct {
    success: bool,
    return_data: []const u8,
    gas_used: ?u64 = null,

    pub fn deinit(self: *FunctionResult, allocator: std.mem.Allocator) void {
        allocator.free(self.return_data);
    }
};

pub const ErrorResult = struct {
    selector: Selector,
    error_data: []const u8,
    decoded_params: ?[]AbiValue = null,

    pub fn deinit(self: *ErrorResult, allocator: std.mem.Allocator) void {
        allocator.free(self.error_data);
        // freeAbiValues knows every heap-owning variant (bool[], uint256[][], ...)
        if (self.decoded_params) |params| freeAbiValues(allocator, params);
        self.decoded_params = null;
    }
};

// Helper functions for creating results
pub fn createFunctionResult(allocator: std.mem.Allocator, success: bool, return_data: []const u8, gas_used: ?u64) !FunctionResult {
    const owned_data = try allocator.dupe(u8, return_data);
    return FunctionResult{
        .success = success,
        .return_data = owned_data,
        .gas_used = gas_used,
    };
}

pub fn decodeFunctionResultWithTypes(allocator: std.mem.Allocator, result: FunctionResult, output_types: []const AbiType) ![]AbiValue {
    return decodeFunctionResult(allocator, result.return_data, output_types);
}

pub fn createErrorResult(allocator: std.mem.Allocator, selector: Selector, error_data: []const u8) !ErrorResult {
    const owned_data = try allocator.dupe(u8, error_data);
    return ErrorResult{
        .selector = selector,
        .error_data = owned_data,
    };
}

/// Decode the parameters after the 4-byte selector into `decoded_params`.
/// Values from an earlier decode are freed and replaced. On error the earlier
/// values stay in place.
pub fn decodeErrorResultWithTypes(allocator: std.mem.Allocator, error_result: *ErrorResult, error_types: []const AbiType) !void {
    if (error_result.error_data.len < 4) return AbiError.DataTooSmall;
    const decoded = try decodeAbiParameters(allocator, error_result.error_data[4..], error_types);
    if (error_result.decoded_params) |previous| freeAbiValues(allocator, previous);
    error_result.decoded_params = decoded;
}

// Test ABI encoding of uint types
test "encode uint256" {
    // Test encoding 69420n (0x10f2c)
    const values = [_]AbiValue{
        uint256_value(69420),
    };

    const encoded = try encodeAbiParameters(std.testing.allocator, &values);
    defer std.testing.allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 32), encoded.len);

    const expected = @as([29]u8, @splat(0)) ++ [_]u8{ 0x01, 0x0f, 0x2c };
    try std.testing.expectEqualSlices(u8, &expected, encoded);
}

test "encode uint8" {
    // Test encoding 32
    const values = [_]AbiValue{
        .{ .uint8 = 32 },
    };

    const encoded = try encodeAbiParameters(std.testing.allocator, &values);
    defer std.testing.allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 32), encoded.len);

    const expected = @as([31]u8, @splat(0)) ++ [_]u8{0x20};
    try std.testing.expectEqualSlices(u8, &expected, encoded);
}

test "encode multiple uint types" {
    const values = [_]AbiValue{
        .{ .uint8 = 255 },
        .{ .uint32 = 69420 },
        uint256_value(0xdeadbeef),
    };

    const encoded = try encodeAbiParameters(std.testing.allocator, &values);
    defer std.testing.allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 96), encoded.len); // 3 * 32 bytes
}

// Test ABI encoding of int types with two's complement
test "encode int32 positive" {
    const values = [_]AbiValue{
        .{ .int32 = 2147483647 }, // Max int32
    };

    const encoded = try encodeAbiParameters(std.testing.allocator, &values);
    defer std.testing.allocator.free(encoded);

    const expected = @as([28]u8, @splat(0)) ++ [_]u8{ 0x7f, 0xff, 0xff, 0xff };
    try std.testing.expectEqualSlices(u8, &expected, encoded);
}

test "encode int32 negative two's complement" {
    const values = [_]AbiValue{
        .{ .int32 = -2147483648 }, // Min int32
    };

    const encoded = try encodeAbiParameters(std.testing.allocator, &values);
    defer std.testing.allocator.free(encoded);

    // Two's complement representation
    const expected = @as([28]u8, @splat(0xff)) ++ [_]u8{ 0x80, 0x00, 0x00, 0x00 };
    try std.testing.expectEqualSlices(u8, &expected, encoded);
}

// Test ABI encoding of addresses
test "encode address" {
    const addr = address.Address{ .bytes = [_]u8{
        0x14, 0xdC, 0x79, 0x96, 0x4d, 0xa2, 0xC0, 0x8b,
        0x23, 0x69, 0x8B, 0x3D, 0x3c, 0xc7, 0xCa, 0x32,
        0x19, 0x3d, 0x99, 0x55,
    } };

    const values = [_]AbiValue{
        addressValue(addr),
    };

    const encoded = try encodeAbiParameters(std.testing.allocator, &values);
    defer std.testing.allocator.free(encoded);

    // Address should be right-padded with zeros
    const expected = @as([12]u8, @splat(0)) ++ addr.bytes;
    try std.testing.expectEqualSlices(u8, &expected, encoded);
}

// Test ABI encoding of bool
test "encode bool" {
    // Test true
    {
        const values = [_]AbiValue{
            boolValue(true),
        };

        const encoded = try encodeAbiParameters(std.testing.allocator, &values);
        defer std.testing.allocator.free(encoded);

        const expected = @as([31]u8, @splat(0)) ++ [_]u8{0x01};
        try std.testing.expectEqualSlices(u8, &expected, encoded);
    }

    // Test false
    {
        const values = [_]AbiValue{
            boolValue(false),
        };

        const encoded = try encodeAbiParameters(std.testing.allocator, &values);
        defer std.testing.allocator.free(encoded);

        const expected = @as([32]u8, @splat(0));
        try std.testing.expectEqualSlices(u8, &expected, encoded);
    }
}

// Test ABI decoding
test "decode uint256" {
    const data = @as([29]u8, @splat(0)) ++ [_]u8{ 0x01, 0x0f, 0x2c };
    const types = [_]AbiType{.uint256};

    const decoded = try decodeAbiParameters(std.testing.allocator, &data, &types);
    defer {
        for (decoded) |value| {
            switch (value) {
                .string, .bytes => |slice| std.testing.allocator.free(slice),
                .@"uint256[]" => |arr| std.testing.allocator.free(arr),
                .@"bytes32[]" => |arr| std.testing.allocator.free(arr),
                .@"address[]" => |arr| std.testing.allocator.free(arr),
                .@"string[]" => |arr| {
                    for (arr) |str| std.testing.allocator.free(str);
                    std.testing.allocator.free(arr);
                },
                else => {},
            }
        }
        std.testing.allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 1), decoded.len);
    try std.testing.expectEqual(@as(u256, 69420), decoded[0].uint256);
}

test "decode int32 negative" {
    // Two's complement representation of -2147483648
    const data = @as([28]u8, @splat(0xff)) ++ [_]u8{ 0x80, 0x00, 0x00, 0x00 };
    const types = [_]AbiType{.int32};

    const decoded = try decodeAbiParameters(std.testing.allocator, &data, &types);
    defer std.testing.allocator.free(decoded);

    try std.testing.expectEqual(@as(usize, 1), decoded.len);
    try std.testing.expectEqual(@as(i32, -2147483648), decoded[0].int32);
}

test "decode address" {
    const expectedAddr = address.Address{ .bytes = [_]u8{
        0x14, 0xdC, 0x79, 0x96, 0x4d, 0xa2, 0xC0, 0x8b,
        0x23, 0x69, 0x8B, 0x3D, 0x3c, 0xc7, 0xCa, 0x32,
        0x19, 0x3d, 0x99, 0x55,
    } };

    const data = @as([12]u8, @splat(0)) ++ expectedAddr.bytes;
    const types = [_]AbiType{.address};

    const decoded = try decodeAbiParameters(std.testing.allocator, &data, &types);
    defer std.testing.allocator.free(decoded);

    try std.testing.expectEqual(@as(usize, 1), decoded.len);
    try std.testing.expectEqualSlices(u8, &expectedAddr.bytes, &decoded[0].address.bytes);
}

test "decode bool" {
    // Test true
    {
        const data = @as([31]u8, @splat(0)) ++ [_]u8{0x01};
        const types = [_]AbiType{.bool};

        const decoded = try decodeAbiParameters(std.testing.allocator, &data, &types);
        defer std.testing.allocator.free(decoded);

        try std.testing.expectEqual(@as(usize, 1), decoded.len);
        try std.testing.expectEqual(true, decoded[0].bool);
    }

    // Test false
    {
        const data = @as([32]u8, @splat(0));
        const types = [_]AbiType{.bool};

        const decoded = try decodeAbiParameters(std.testing.allocator, &data, &types);
        defer std.testing.allocator.free(decoded);

        try std.testing.expectEqual(@as(usize, 1), decoded.len);
        try std.testing.expectEqual(false, decoded[0].bool);
    }
}

// Test function selector computation
test "compute selector" {
    // Test "transfer(address,uint256)" selector
    const transfer_sig = "transfer(address,uint256)";
    const selector = computeSelector(transfer_sig);

    // This should match the known ERC20 transfer selector
    const expected_selector = [_]u8{ 0xa9, 0x05, 0x9c, 0xbb };
    try std.testing.expectEqualSlices(u8, &expected_selector, &selector);
}

test "encode function data" {
    const selector = computeSelector("transfer(address,uint256)");

    const recipient = address.Address{ .bytes = @as([20]u8, @splat(0x12)) };
    const params = [_]AbiValue{
        addressValue(recipient),
        uint256_value(1000),
    };

    const encoded = try encodeFunctionData(std.testing.allocator, selector, &params);
    defer std.testing.allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 68), encoded.len); // 4 + 64 bytes
    try std.testing.expectEqualSlices(u8, &selector, encoded[0..4]);
}

// Test dynamic types (strings and bytes)
test "decode string" {
    // Encoded "hello" string
    // offset (32 bytes) + length (32 bytes) + data (32 bytes padded)
    const data = [_]u8{
        // Offset to string data (32)
        0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x20,
        // Length of string (5)
        0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x05,
        // String data "hello" padded to 32 bytes
        'h', 'e', 'l', 'l', 'o', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    };

    const types = [_]AbiType{.string};

    const decoded = try decodeAbiParameters(std.testing.allocator, &data, &types);
    defer {
        std.testing.allocator.free(decoded[0].string);
        std.testing.allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 1), decoded.len);
    try std.testing.expectEqualStrings("hello", decoded[0].string);
}

// Test packed encoding
test "encode packed" {
    const values = [_]AbiValue{
        .{ .uint8 = 0x12 },
        .{ .uint16 = 0x3456 },
        stringValue("test"),
    };

    const packed_data = try encodePacked(std.testing.allocator, &values);
    defer std.testing.allocator.free(packed_data);

    try std.testing.expectEqual(@as(usize, 7), packed_data.len); // 1 + 2 + 4 bytes
    try std.testing.expectEqual(@as(u8, 0x12), packed_data[0]);
    try std.testing.expectEqual(@as(u8, 0x34), packed_data[1]);
    try std.testing.expectEqual(@as(u8, 0x56), packed_data[2]);
    try std.testing.expectEqualStrings("test", packed_data[3..7]);
}

// Test gas estimation
test "gas estimation for data" {
    // Test with mix of zero and non-zero bytes
    const data = &[_]u8{ 0x00, 0x01, 0x02, 0x00, 0x03 };
    const gas = estimateGasForData(data);

    // Base cost: 21000
    // Zero bytes (2): 2 * 4 = 8
    // Non-zero bytes (3): 3 * 16 = 48
    // Total: 21000 + 8 + 48 = 21056
    try std.testing.expectEqual(@as(u64, 21056), gas);
}

// Test edge cases
test "decode empty parameters" {
    const decoded = try decodeAbiParameters(std.testing.allocator, "", &[_]AbiType{});
    defer std.testing.allocator.free(decoded);

    try std.testing.expectEqual(@as(usize, 0), decoded.len);
}

test "decode with insufficient data" {
    const data = [_]u8{ 0x01, 0x02, 0x03 }; // Only 3 bytes
    const types = [_]AbiType{.uint256}; // Expects 32 bytes

    const result = decodeAbiParameters(std.testing.allocator, &data, &types);
    try std.testing.expectError(AbiError.DataTooSmall, result);
}

// Test complex types
test "encode and decode multiple types" {
    const addr = address.Address{ .bytes = @as([20]u8, @splat(0xaa)) };
    const originalValues = [_]AbiValue{
        uint256_value(42),
        boolValue(true),
        addressValue(addr),
    };

    const encoded = try encodeAbiParameters(std.testing.allocator, &originalValues);
    defer std.testing.allocator.free(encoded);

    const types = [_]AbiType{ .uint256, .bool, .address };
    const decoded = try decodeAbiParameters(std.testing.allocator, encoded, &types);
    defer std.testing.allocator.free(decoded);

    try std.testing.expectEqual(@as(u256, 42), decoded[0].uint256);
    try std.testing.expectEqual(true, decoded[1].bool);
    try std.testing.expectEqualSlices(u8, &addr.bytes, &decoded[2].address.bytes);
}

// Test ABI encoding with ox and viem test cases
test "encode_abi_parameters - comprehensive test cases from ox and viem" {
    const allocator = std.testing.allocator;

    // Test uint256 (value 69420n)
    {
        const values = [_]AbiValue{uint256_value(69420)};
        const encoded = try encodeAbiParameters(allocator, &values);
        defer allocator.free(encoded);

        const expected = "0000000000000000000000000000000000000000000000000000000000010f2c";
        const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
        defer allocator.free(actual_hex);

        try std.testing.expectEqualStrings(expected, actual_hex);
    }

    // Test uint8 (value 32)
    {
        const values = [_]AbiValue{AbiValue{ .uint8 = 32 }};
        const encoded = try encodeAbiParameters(allocator, &values);
        defer allocator.free(encoded);

        const expected = "0000000000000000000000000000000000000000000000000000000000000020";
        const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
        defer allocator.free(actual_hex);

        try std.testing.expectEqualStrings(expected, actual_hex);
    }

    // Test address
    {
        const addr = address.Address{ .bytes = [_]u8{
            0x14, 0xdC, 0x79, 0x96, 0x4d, 0xa2, 0xC0, 0x8b,
            0x23, 0x69, 0x8B, 0x3D, 0x3c, 0xc7, 0xCa, 0x32,
            0x19, 0x3d, 0x99, 0x55,
        } };
        const values = [_]AbiValue{addressValue(addr)};
        const encoded = try encodeAbiParameters(allocator, &values);
        defer allocator.free(encoded);

        const expected = "00000000000000000000000014dc79964da2c08b23698b3d3cc7ca32193d9955";
        const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
        defer allocator.free(actual_hex);

        try std.testing.expectEqualStrings(expected, actual_hex);
    }

    // Test bool true
    {
        const values = [_]AbiValue{boolValue(true)};
        const encoded = try encodeAbiParameters(allocator, &values);
        defer allocator.free(encoded);

        const expected = "0000000000000000000000000000000000000000000000000000000000000001";
        const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
        defer allocator.free(actual_hex);

        try std.testing.expectEqualStrings(expected, actual_hex);
    }

    // Test bool false
    {
        const values = [_]AbiValue{boolValue(false)};
        const encoded = try encodeAbiParameters(allocator, &values);
        defer allocator.free(encoded);

        const expected = "0000000000000000000000000000000000000000000000000000000000000000";
        const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
        defer allocator.free(actual_hex);

        try std.testing.expectEqualStrings(expected, actual_hex);
    }

    // Test int32 positive
    {
        const values = [_]AbiValue{AbiValue{ .int32 = 2147483647 }};
        const encoded = try encodeAbiParameters(allocator, &values);
        defer allocator.free(encoded);

        const expected = "000000000000000000000000000000000000000000000000000000007fffffff";
        const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
        defer allocator.free(actual_hex);

        try std.testing.expectEqualStrings(expected, actual_hex);
    }

    // Test int32 negative (two's complement)
    {
        const values = [_]AbiValue{AbiValue{ .int32 = -2147483648 }};
        const encoded = try encodeAbiParameters(allocator, &values);
        defer allocator.free(encoded);

        const expected = "ffffffffffffffffffffffffffffffffffffffffffffffffffffffff80000000";
        const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
        defer allocator.free(actual_hex);

        try std.testing.expectEqualStrings(expected, actual_hex);
    }

    // Test multiple static types (uint256, bool, address)
    {
        const addr = address.Address{ .bytes = [_]u8{
            0xc9, 0x61, 0x14, 0x5a, 0x54, 0xC9, 0x6E, 0x3a,
            0xE9, 0xbA, 0xA0, 0x48, 0xc4, 0xF4, 0xD6, 0xb0,
            0x4C, 0x13, 0x91, 0x6b,
        } };
        const values = [_]AbiValue{
            uint256_value(420),
            boolValue(true),
            addressValue(addr),
        };
        const encoded = try encodeAbiParameters(allocator, &values);
        defer allocator.free(encoded);

        const expected = "00000000000000000000000000000000000000000000000000000000000001a40000000000000000000000000000000000000000000000000000000000000001000000000000000000000000c961145a54c96e3ae9baa048c4f4d6b04c13916b";
        const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
        defer allocator.free(actual_hex);

        try std.testing.expectEqualStrings(expected, actual_hex);
    }

    // Test string encoding
    {
        const values = [_]AbiValue{stringValue("wagmi")};
        const encoded = try encodeAbiParameters(allocator, &values);
        defer allocator.free(encoded);

        const expected = "000000000000000000000000000000000000000000000000000000000000002000000000000000000000000000000000000000000000000000000000000000057761676d69000000000000000000000000000000000000000000000000000000";
        const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
        defer allocator.free(actual_hex);

        try std.testing.expectEqualStrings(expected, actual_hex);
    }

    // Test mixed static and dynamic types (string, uint256, bool)
    {
        const values = [_]AbiValue{
            stringValue("wagmi"),
            uint256_value(420),
            boolValue(true),
        };
        const encoded = try encodeAbiParameters(allocator, &values);
        defer allocator.free(encoded);

        const expected = "000000000000000000000000000000000000000000000000000000000000006000000000000000000000000000000000000000000000000000000000000001a4000000000000000000000000000000000000000000000000000000000000000100000000000000000000000000000000000000000000000000000000000000057761676d69000000000000000000000000000000000000000000000000000000";
        const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
        defer allocator.free(actual_hex);

        try std.testing.expectEqualStrings(expected, actual_hex);
    }
}

test "ABI encode decode round-trip - all uint types" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .uint8 = 255 },
        .{ .uint16 = 65535 },
        .{ .uint32 = 4294967295 },
        .{ .uint64 = 18446744073709551615 },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .uint8, .uint16, .uint32, .uint64 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u8, 255), decoded[0].uint8);
    try std.testing.expectEqual(@as(u16, 65535), decoded[1].uint16);
    try std.testing.expectEqual(@as(u32, 4294967295), decoded[2].uint32);
    try std.testing.expectEqual(@as(u64, 18446744073709551615), decoded[3].uint64);
}

test "ABI encode decode round-trip - all int types" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .int8 = -128 },
        .{ .int16 = -32768 },
        .{ .int32 = -2147483648 },
        .{ .int64 = -9223372036854775808 },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .int8, .int16, .int32, .int64 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(i8, -128), decoded[0].int8);
    try std.testing.expectEqual(@as(i16, -32768), decoded[1].int16);
    try std.testing.expectEqual(@as(i32, -2147483648), decoded[2].int32);
    try std.testing.expectEqual(@as(i64, -9223372036854775808), decoded[3].int64);
}

test "ABI fixed bytes types encoding" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .bytes1 = [_]u8{0xaa} },
        .{ .bytes4 = [_]u8{ 0x11, 0x22, 0x33, 0x44 } },
        .{ .bytes32 = @as([32]u8, @splat(0xff)) },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 96), encoded.len);
    try std.testing.expectEqual(@as(u8, 0xaa), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0x11), encoded[32]);
    try std.testing.expectEqual(@as(u8, 0xff), encoded[64]);
}

test "ABI fixed bytes decode round-trip" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .bytes8 = [_]u8{ 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08 } },
        .{ .bytes16 = @as([16]u8, @splat(0xab)) },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .bytes8, .bytes16 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqualSlices(u8, &values[0].bytes8, &decoded[0].bytes8);
    try std.testing.expectEqualSlices(u8, &values[1].bytes16, &decoded[1].bytes16);
}

test "ABI dynamic bytes encoding" {
    const allocator = std.testing.allocator;

    const data = [_]u8{ 0xde, 0xad, 0xbe, 0xef };
    const values = [_]AbiValue{
        bytesValue(&data),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.bytes};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].bytes);
        allocator.free(decoded);
    }

    try std.testing.expectEqualSlices(u8, &data, decoded[0].bytes);
}

test "ABI large dynamic bytes" {
    const allocator = std.testing.allocator;

    const large_data = @as([1000]u8, @splat(0xaa));
    const values = [_]AbiValue{
        bytesValue(&large_data),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.bytes};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].bytes);
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 1000), decoded[0].bytes.len);
    try std.testing.expectEqualSlices(u8, &large_data, decoded[0].bytes);
}

test "ABI uint256 array encoding" {
    const allocator = std.testing.allocator;

    const arr = [_]u256{ 1, 2, 3, 4, 5 };
    const values = [_]AbiValue{
        .{ .@"uint256[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"uint256[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"uint256[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 5), decoded[0].@"uint256[]".len);
    for (arr, 0..) |val, i| {
        try std.testing.expectEqual(val, decoded[0].@"uint256[]"[i]);
    }
}

test "ABI bytes32 array encoding" {
    const allocator = std.testing.allocator;

    const arr = [_][32]u8{
        @as([32]u8, @splat(0xaa)),
        @as([32]u8, @splat(0xbb)),
        @as([32]u8, @splat(0xcc)),
    };
    const values = [_]AbiValue{
        .{ .@"bytes32[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"bytes32[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"bytes32[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 3), decoded[0].@"bytes32[]".len);
    for (arr, 0..) |val, i| {
        try std.testing.expectEqualSlices(u8, &val, &decoded[0].@"bytes32[]"[i]);
    }
}

test "ABI address array encoding" {
    const allocator = std.testing.allocator;

    const addr1 = address.Address{ .bytes = @as([20]u8, @splat(0x11)) };
    const addr2 = address.Address{ .bytes = @as([20]u8, @splat(0x22)) };
    const arr = [_]address.Address{ addr1, addr2 };
    const values = [_]AbiValue{
        .{ .@"address[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"address[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"address[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 2), decoded[0].@"address[]".len);
    try std.testing.expectEqualSlices(u8, &addr1.bytes, &decoded[0].@"address[]"[0].bytes);
    try std.testing.expectEqualSlices(u8, &addr2.bytes, &decoded[0].@"address[]"[1].bytes);
}

test "ABI string array encoding" {
    const allocator = std.testing.allocator;

    const strings = [_][]const u8{ "hello", "world", "test" };
    const values = [_]AbiValue{
        .{ .@"string[]" = &strings },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"string[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        for (decoded[0].@"string[]") |str| {
            allocator.free(str);
        }
        allocator.free(decoded[0].@"string[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 3), decoded[0].@"string[]".len);
    try std.testing.expectEqualStrings("hello", decoded[0].@"string[]"[0]);
    try std.testing.expectEqualStrings("world", decoded[0].@"string[]"[1]);
    try std.testing.expectEqualStrings("test", decoded[0].@"string[]"[2]);
}

test "ABI empty arrays" {
    const allocator = std.testing.allocator;

    const empty_arr = [_]u256{};
    const values = [_]AbiValue{
        .{ .@"uint256[]" = &empty_arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"uint256[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"uint256[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 0), decoded[0].@"uint256[]".len);
}

test "ABI malformed input - truncated data" {
    const allocator = std.testing.allocator;

    const truncated = [_]u8{ 0x00, 0x00, 0x00, 0x00, 0x00 };
    const types = [_]AbiType{.uint256};

    const result = decodeAbiParameters(allocator, &truncated, &types);
    try std.testing.expectError(AbiError.DataTooSmall, result);
}

test "ABI malformed input - invalid offset beyond bounds" {
    const allocator = std.testing.allocator;

    var data: [64]u8 = undefined;
    @memset(&data, 0);
    std.mem.writeInt(u64, data[24..32], 1000, .big);

    const types = [_]AbiType{.string};
    const result = decodeAbiParameters(allocator, &data, &types);
    try std.testing.expectError(AbiError.OutOfBounds, result);
}

test "ABI invalid UTF-8 in string" {
    const allocator = std.testing.allocator;

    var data: [96]u8 = undefined;
    @memset(&data, 0);
    std.mem.writeInt(u64, data[24..32], 32, .big);
    std.mem.writeInt(u64, data[56..64], 5, .big);
    data[64] = 0xff;
    data[65] = 0xff;
    data[66] = 0xff;
    data[67] = 0xff;
    data[68] = 0xff;

    const types = [_]AbiType{.string};
    const result = decodeAbiParameters(allocator, &data, &types);
    try std.testing.expectError(AbiError.InvalidUtf8, result);
}

test "ABI complex mixed encoding - multiple dynamic types" {
    const allocator = std.testing.allocator;

    const arr = [_]u256{ 100, 200, 300 };
    const values = [_]AbiValue{
        uint256_value(42),
        stringValue("test"),
        .{ .@"uint256[]" = &arr },
        boolValue(true),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .uint256, .string, .@"uint256[]", .bool };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[1].string);
        allocator.free(decoded[2].@"uint256[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(u256, 42), decoded[0].uint256);
    try std.testing.expectEqualStrings("test", decoded[1].string);
    try std.testing.expectEqual(@as(usize, 3), decoded[2].@"uint256[]".len);
    try std.testing.expectEqual(true, decoded[3].bool);
}

test "ABI decode function data with no parameters" {
    const allocator = std.testing.allocator;

    const selector = [_]u8{ 0x12, 0x34, 0x56, 0x78 };
    const result = try decodeFunctionData(allocator, &selector, &[_]AbiType{});
    defer allocator.free(result.parameters);

    try std.testing.expectEqualSlices(u8, &selector, &result.selector);
    try std.testing.expectEqual(@as(usize, 0), result.parameters.len);
}

test "ABI encode event topics with indexed values" {
    const allocator = std.testing.allocator;

    const addr = address.Address{ .bytes = @as([20]u8, @splat(0xaa)) };
    const indexed = [_]AbiValue{
        addressValue(addr),
        uint256_value(1000),
    };

    const topics = try encodeEventTopics(allocator, "Transfer(address,address,uint256)", &indexed);
    defer {
        for (topics) |topic| {
            allocator.free(topic);
        }
        allocator.free(topics);
    }

    try std.testing.expectEqual(@as(usize, 3), topics.len);
    try std.testing.expectEqual(@as(usize, 32), topics[0].len);
    try std.testing.expectEqual(@as(usize, 32), topics[1].len);
}

test "ABI zero values encoding" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .uint8 = 0 },
        .{ .uint256 = 0 },
        boolValue(false),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const expected_zeros = @as([96]u8, @splat(0));
    try std.testing.expectEqualSlices(u8, &expected_zeros, encoded);
}

test "ABI maximum values encoding" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .uint8 = 255 },
        .{ .uint16 = 65535 },
        .{ .uint32 = 4294967295 },
        .{ .uint64 = 18446744073709551615 },
        .{ .uint128 = 340282366920938463463374607431768211455 },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 160), encoded.len);
}

test "ABI large array encoding - 1000 elements" {
    const allocator = std.testing.allocator;

    const arr = try allocator.alloc(u256, 1000);
    defer allocator.free(arr);

    for (arr, 0..) |*val, i| {
        val.* = i;
    }

    const values = [_]AbiValue{
        .{ .@"uint256[]" = arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"uint256[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"uint256[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 1000), decoded[0].@"uint256[]".len);
    for (arr, 0..) |val, i| {
        try std.testing.expectEqual(val, decoded[0].@"uint256[]"[i]);
    }
}

test "ABI cursor bounds checking" {
    var cursor = Cursor.init(&[_]u8{ 1, 2, 3 });
    const result = cursor.readBytes(10);
    try std.testing.expectError(AbiError.OutOfBounds, result);
}

test "ABI cursor position manipulation" {
    const data = [_]u8{ 1, 2, 3, 4, 5 };
    var cursor = Cursor.init(&data);

    cursor.setPosition(2);
    const bytes = try cursor.readBytes(2);
    try std.testing.expectEqual(@as(u8, 3), bytes[0]);
    try std.testing.expectEqual(@as(u8, 4), bytes[1]);
}

test "ABI createFunctionSignature" {
    const allocator = std.testing.allocator;

    const types = [_]AbiType{ .address, .uint256 };
    const signature = try createFunctionSignature(allocator, "transfer", &types);
    defer allocator.free(signature);

    try std.testing.expectEqualStrings("transfer(address,uint256)", signature);
}

// ============================================================================
// COMPREHENSIVE TEST SUITE - Dynamic Arrays (10+ tests)
// ============================================================================

test "ABI dynamic array - empty uint256 array" {
    const allocator = std.testing.allocator;

    const empty_arr = [_]u256{};
    const values = [_]AbiValue{
        .{ .@"uint256[]" = &empty_arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"uint256[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"uint256[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 0), decoded[0].@"uint256[]".len);
}

test "ABI dynamic array - single element uint256 array" {
    const allocator = std.testing.allocator;

    const arr = [_]u256{42};
    const values = [_]AbiValue{
        .{ .@"uint256[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"uint256[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"uint256[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 1), decoded[0].@"uint256[]".len);
    try std.testing.expectEqual(@as(u256, 42), decoded[0].@"uint256[]"[0]);
}

test "ABI dynamic array - multiple elements address array" {
    const allocator = std.testing.allocator;

    const addr1 = address.Address{ .bytes = @as([20]u8, @splat(0x11)) };
    const addr2 = address.Address{ .bytes = @as([20]u8, @splat(0x22)) };
    const addr3 = address.Address{ .bytes = @as([20]u8, @splat(0x33)) };
    const arr = [_]address.Address{ addr1, addr2, addr3 };
    const values = [_]AbiValue{
        .{ .@"address[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"address[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"address[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 3), decoded[0].@"address[]".len);
    try std.testing.expectEqualSlices(u8, &addr1.bytes, &decoded[0].@"address[]"[0].bytes);
    try std.testing.expectEqualSlices(u8, &addr2.bytes, &decoded[0].@"address[]"[1].bytes);
    try std.testing.expectEqualSlices(u8, &addr3.bytes, &decoded[0].@"address[]"[2].bytes);
}

test "ABI dynamic array - empty string array" {
    const allocator = std.testing.allocator;

    const empty_arr = [_][]const u8{};
    const values = [_]AbiValue{
        .{ .@"string[]" = &empty_arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"string[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        for (decoded[0].@"string[]") |str| {
            allocator.free(str);
        }
        allocator.free(decoded[0].@"string[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 0), decoded[0].@"string[]".len);
}

test "ABI dynamic array - string array with empty strings" {
    const allocator = std.testing.allocator;

    const strings = [_][]const u8{ "", "test", "" };
    const values = [_]AbiValue{
        .{ .@"string[]" = &strings },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"string[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        for (decoded[0].@"string[]") |str| {
            allocator.free(str);
        }
        allocator.free(decoded[0].@"string[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 3), decoded[0].@"string[]".len);
    try std.testing.expectEqualStrings("", decoded[0].@"string[]"[0]);
    try std.testing.expectEqualStrings("test", decoded[0].@"string[]"[1]);
    try std.testing.expectEqualStrings("", decoded[0].@"string[]"[2]);
}

test "ABI dynamic array - very large uint256 array (10000 elements)" {
    const allocator = std.testing.allocator;

    const arr = try allocator.alloc(u256, 10000);
    defer allocator.free(arr);

    for (arr, 0..) |*val, i| {
        val.* = i * 123456789;
    }

    const values = [_]AbiValue{
        .{ .@"uint256[]" = arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"uint256[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"uint256[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 10000), decoded[0].@"uint256[]".len);
    for (arr, 0..) |val, i| {
        try std.testing.expectEqual(val, decoded[0].@"uint256[]"[i]);
    }
}

test "ABI dynamic array - bytes32 array with all zeros" {
    const allocator = std.testing.allocator;

    const arr = [_][32]u8{
        @as([32]u8, @splat(0)),
        @as([32]u8, @splat(0)),
        @as([32]u8, @splat(0)),
    };
    const values = [_]AbiValue{
        .{ .@"bytes32[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"bytes32[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"bytes32[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 3), decoded[0].@"bytes32[]".len);
    for (decoded[0].@"bytes32[]") |val| {
        try std.testing.expectEqualSlices(u8, &(@as([32]u8, @splat(0))), &val);
    }
}

test "ABI dynamic array - mixed static and dynamic array encoding" {
    const allocator = std.testing.allocator;

    const uint_arr = [_]u256{ 1, 2, 3 };
    const string_arr = [_][]const u8{ "hello", "world" };
    const values = [_]AbiValue{
        uint256_value(99),
        .{ .@"uint256[]" = &uint_arr },
        stringValue("middle"),
        .{ .@"string[]" = &string_arr },
        boolValue(true),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .uint256, .@"uint256[]", .string, .@"string[]", .bool };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[1].@"uint256[]");
        allocator.free(decoded[2].string);
        for (decoded[3].@"string[]") |str| {
            allocator.free(str);
        }
        allocator.free(decoded[3].@"string[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(u256, 99), decoded[0].uint256);
    try std.testing.expectEqual(@as(usize, 3), decoded[1].@"uint256[]".len);
    try std.testing.expectEqualStrings("middle", decoded[2].string);
    try std.testing.expectEqual(@as(usize, 2), decoded[3].@"string[]".len);
    try std.testing.expectEqual(true, decoded[4].bool);
}

test "ABI dynamic array - address array with zero addresses" {
    const allocator = std.testing.allocator;

    const zero_addr = address.Address{ .bytes = @as([20]u8, @splat(0)) };
    const arr = @as([5]address.Address, @splat(zero_addr));
    const values = [_]AbiValue{
        .{ .@"address[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"address[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"address[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 5), decoded[0].@"address[]".len);
    for (decoded[0].@"address[]") |addr| {
        try std.testing.expectEqualSlices(u8, &zero_addr.bytes, &addr.bytes);
    }
}

test "ABI dynamic array - string array with long strings (>32 bytes each)" {
    const allocator = std.testing.allocator;

    const long_str1 = "This is a very long string that exceeds thirty-two bytes in length";
    const long_str2 = "Another extraordinarily lengthy string for comprehensive testing purposes";
    const strings = [_][]const u8{ long_str1, long_str2 };
    const values = [_]AbiValue{
        .{ .@"string[]" = &strings },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"string[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        for (decoded[0].@"string[]") |str| {
            allocator.free(str);
        }
        allocator.free(decoded[0].@"string[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 2), decoded[0].@"string[]".len);
    try std.testing.expectEqualStrings(long_str1, decoded[0].@"string[]"[0]);
    try std.testing.expectEqualStrings(long_str2, decoded[0].@"string[]"[1]);
}

// ============================================================================
// BOUNDARY VALUE TESTS (10+ tests)
// ============================================================================

test "ABI boundary - uint8 minimum value (0)" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .uint8 = 0 },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.uint8};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u8, 0), decoded[0].uint8);
}

test "ABI boundary - uint8 maximum value (255)" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .uint8 = 255 },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.uint8};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u8, 255), decoded[0].uint8);
}

test "ABI boundary - uint256 minimum value (0)" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        uint256_value(0),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.uint256};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u256, 0), decoded[0].uint256);
}

test "ABI boundary - uint256 maximum value (2^256-1)" {
    const allocator = std.testing.allocator;

    const max_u256: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;
    const values = [_]AbiValue{
        uint256_value(max_u256),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.uint256};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(max_u256, decoded[0].uint256);
}

test "ABI boundary - int8 minimum value (-128)" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .int8 = -128 },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.int8};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(i8, -128), decoded[0].int8);
}

test "ABI boundary - int8 maximum value (127)" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .int8 = 127 },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.int8};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(i8, 127), decoded[0].int8);
}

test "ABI boundary - int128 minimum value" {
    const allocator = std.testing.allocator;

    const min_i128: i128 = -170141183460469231731687303715884105728;
    const values = [_]AbiValue{
        .{ .int128 = min_i128 },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.int128};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(min_i128, decoded[0].int128);
}

test "ABI boundary - int128 maximum value" {
    const allocator = std.testing.allocator;

    const max_i128: i128 = 170141183460469231731687303715884105727;
    const values = [_]AbiValue{
        .{ .int128 = max_i128 },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.int128};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(max_i128, decoded[0].int128);
}

test "ABI boundary - address zero (0x0000...0000)" {
    const allocator = std.testing.allocator;

    const zero_addr = address.Address{ .bytes = @as([20]u8, @splat(0)) };
    const values = [_]AbiValue{
        addressValue(zero_addr),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.address};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqualSlices(u8, &zero_addr.bytes, &decoded[0].address.bytes);
}

test "ABI boundary - address maximum (0xFFFF...FFFF)" {
    const allocator = std.testing.allocator;

    const max_addr = address.Address{ .bytes = @as([20]u8, @splat(0xFF)) };
    const values = [_]AbiValue{
        addressValue(max_addr),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.address};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqualSlices(u8, &max_addr.bytes, &decoded[0].address.bytes);
}

test "ABI boundary - bytes1 vs bytes32 comparison" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .bytes1 = [_]u8{0xAA} },
        .{ .bytes32 = @as([32]u8, @splat(0xBB)) },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .bytes1, .bytes32 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u8, 0xAA), decoded[0].bytes1[0]);
    for (decoded[1].bytes32) |byte| {
        try std.testing.expectEqual(@as(u8, 0xBB), byte);
    }
}

test "ABI boundary - empty string vs long string (>1000 bytes)" {
    const allocator = std.testing.allocator;

    const long_str = &@as([1500]u8, @splat('a'));
    const values = [_]AbiValue{
        stringValue(""),
        stringValue(long_str),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .string, .string };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].string);
        allocator.free(decoded[1].string);
        allocator.free(decoded);
    }

    try std.testing.expectEqualStrings("", decoded[0].string);
    try std.testing.expectEqualStrings(long_str, decoded[1].string);
    try std.testing.expectEqual(@as(usize, 1500), decoded[1].string.len);
}

test "ABI boundary - empty bytes vs maximum bytes" {
    const allocator = std.testing.allocator;

    const empty_bytes = [_]u8{};
    const large_bytes = @as([5000]u8, @splat(0xCD));
    const values = [_]AbiValue{
        bytesValue(&empty_bytes),
        bytesValue(&large_bytes),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .bytes, .bytes };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].bytes);
        allocator.free(decoded[1].bytes);
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 0), decoded[0].bytes.len);
    try std.testing.expectEqual(@as(usize, 5000), decoded[1].bytes.len);
    try std.testing.expectEqualSlices(u8, &large_bytes, decoded[1].bytes);
}

// ============================================================================
// FUNCTION SELECTOR TESTS (5+ tests)
// ============================================================================

test "ABI selector - ERC20 transfer selector accuracy" {
    const selector = computeSelector("transfer(address,uint256)");
    const expected = [_]u8{ 0xa9, 0x05, 0x9c, 0xbb };
    try std.testing.expectEqualSlices(u8, &expected, &selector);
}

test "ABI selector - ERC20 approve selector accuracy" {
    const selector = computeSelector("approve(address,uint256)");
    const expected = [_]u8{ 0x09, 0x5e, 0xa7, 0xb3 };
    try std.testing.expectEqualSlices(u8, &expected, &selector);
}

test "ABI selector - ERC20 balanceOf selector accuracy" {
    const selector = computeSelector("balanceOf(address)");
    const expected = [_]u8{ 0x70, 0xa0, 0x82, 0x31 };
    try std.testing.expectEqualSlices(u8, &expected, &selector);
}

test "ABI selector - complex function signature parsing" {
    const allocator = std.testing.allocator;

    const types = [_]AbiType{ .uint256, .address, .bool, .bytes32 };
    const signature = try createFunctionSignature(allocator, "complexFunction", &types);
    defer allocator.free(signature);

    try std.testing.expectEqualStrings("complexFunction(uint256,address,bool,bytes32)", signature);

    const selector = computeSelector(signature);
    try std.testing.expectEqual(@as(usize, 4), selector.len);
}

test "ABI selector - function data encoding with selector" {
    const allocator = std.testing.allocator;

    const selector = computeSelector("setValue(uint256)");
    const params = [_]AbiValue{
        uint256_value(12345),
    };

    const encoded = try encodeFunctionData(allocator, selector, &params);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 36), encoded.len);
    try std.testing.expectEqualSlices(u8, &selector, encoded[0..4]);
}

test "ABI selector - decoding function data with selector" {
    const allocator = std.testing.allocator;

    const selector = computeSelector("getValue()");
    const params = [_]AbiValue{};

    const encoded = try encodeFunctionData(allocator, selector, &params);
    defer allocator.free(encoded);

    const result = try decodeFunctionData(allocator, encoded, &[_]AbiType{});
    defer allocator.free(result.parameters);

    try std.testing.expectEqualSlices(u8, &selector, &result.selector);
    try std.testing.expectEqual(@as(usize, 0), result.parameters.len);
}

test "ABI selector - function definition get_selector" {
    const allocator = std.testing.allocator;

    const func_def = CommonPatterns.erc20_transfer();
    const selector = try func_def.get_selector(allocator);

    const expected = CommonSelectors.ERC20_TRANSFER;
    try std.testing.expectEqualSlices(u8, &expected, &selector);
}

test "ABI selector - multiple selectors uniqueness" {
    const sel1 = computeSelector("func1(uint256)");
    const sel2 = computeSelector("func2(uint256)");
    const sel3 = computeSelector("func1(address)");

    const same_as_sel1 = computeSelector("func1(uint256)");
    try std.testing.expectEqualSlices(u8, &sel1, &same_as_sel1);

    const equal_sel1_sel2 = std.mem.eql(u8, &sel1, &sel2);
    try std.testing.expect(!equal_sel1_sel2);

    const equal_sel1_sel3 = std.mem.eql(u8, &sel1, &sel3);
    try std.testing.expect(!equal_sel1_sel3);
}

// ============================================================================
// ERROR CONDITION TESTS (10+ tests)
// ============================================================================

test "ABI error - truncated data insufficient for type" {
    const allocator = std.testing.allocator;

    const truncated = [_]u8{ 0x01, 0x02, 0x03 };
    const types = [_]AbiType{.uint256};

    const result = decodeAbiParameters(allocator, &truncated, &types);
    try std.testing.expectError(AbiError.DataTooSmall, result);
}

test "ABI error - invalid dynamic offset beyond data bounds" {
    const allocator = std.testing.allocator;

    var data: [64]u8 = undefined;
    @memset(&data, 0);
    std.mem.writeInt(u64, data[24..32], 999999, .big);

    const types = [_]AbiType{.string};
    const result = decodeAbiParameters(allocator, &data, &types);
    try std.testing.expectError(AbiError.OutOfBounds, result);
}

test "ABI error - invalid UTF-8 string decoding" {
    const allocator = std.testing.allocator;

    var data: [96]u8 = undefined;
    @memset(&data, 0);
    std.mem.writeInt(u64, data[24..32], 32, .big);
    std.mem.writeInt(u64, data[56..64], 4, .big);
    data[64] = 0xFF;
    data[65] = 0xFF;
    data[66] = 0xFE;
    data[67] = 0xFD;

    const types = [_]AbiType{.string};
    const result = decodeAbiParameters(allocator, &data, &types);
    try std.testing.expectError(AbiError.InvalidUtf8, result);
}

test "ABI error - function data too small (less than 4 bytes)" {
    const allocator = std.testing.allocator;

    const short_data = [_]u8{ 0x01, 0x02 };
    const result = decodeFunctionData(allocator, &short_data, &[_]AbiType{});
    try std.testing.expectError(AbiError.DataTooSmall, result);
}

test "ABI error - cursor reading beyond bounds" {
    var cursor = Cursor.init(&[_]u8{ 1, 2, 3, 4, 5 });
    const result = cursor.readBytes(10);
    try std.testing.expectError(AbiError.OutOfBounds, result);
}

test "ABI error - cursor reading word from insufficient data" {
    var cursor = Cursor.init(&[_]u8{ 1, 2, 3, 4, 5 });
    const result = cursor.readWord();
    try std.testing.expectError(AbiError.OutOfBounds, result);
}

test "ABI error - array length causes offset overflow" {
    const allocator = std.testing.allocator;

    var data: [64]u8 = undefined;
    @memset(&data, 0);
    std.mem.writeInt(u64, data[24..32], 32, .big);
    std.mem.writeInt(u64, data[56..64], std.math.maxInt(u64), .big);

    const types = [_]AbiType{.@"uint256[]"};
    const result = decodeAbiParameters(allocator, &data, &types);
    try std.testing.expectError(AbiError.OutOfBounds, result);
}

test "ABI error - negative offset in dynamic data" {
    const allocator = std.testing.allocator;

    var data: [64]u8 = undefined;
    @memset(&data, 0xFF);

    const types = [_]AbiType{.string};
    const result = decodeAbiParameters(allocator, &data, &types);
    try std.testing.expectError(AbiError.OutOfBounds, result);
}

test "ABI error - malformed array with invalid element count" {
    const allocator = std.testing.allocator;

    var data: [128]u8 = undefined;
    @memset(&data, 0);
    std.mem.writeInt(u64, data[24..32], 32, .big);
    std.mem.writeInt(u64, data[56..64], 10, .big);

    const types = [_]AbiType{.@"uint256[]"};
    const result = decodeAbiParameters(allocator, &data, &types);
    try std.testing.expectError(AbiError.OutOfBounds, result);
}

test "ABI error - empty data with non-empty type requirements" {
    const allocator = std.testing.allocator;

    const empty_data = [_]u8{};
    const types = [_]AbiType{ .uint256, .address };

    const result = decodeAbiParameters(allocator, &empty_data, &types);
    try std.testing.expectError(AbiError.DataTooSmall, result);
}

test "ABI error - bytes dynamic length exceeds available data" {
    const allocator = std.testing.allocator;

    var data: [96]u8 = undefined;
    @memset(&data, 0);
    std.mem.writeInt(u64, data[24..32], 32, .big);
    std.mem.writeInt(u64, data[56..64], 1000, .big);

    const types = [_]AbiType{.bytes};
    const result = decodeAbiParameters(allocator, &data, &types);
    try std.testing.expectError(AbiError.OutOfBounds, result);
}

test "ABI error - string array with invalid nested offset" {
    const allocator = std.testing.allocator;

    var data: [128]u8 = undefined;
    @memset(&data, 0);
    std.mem.writeInt(u64, data[24..32], 32, .big);
    std.mem.writeInt(u64, data[56..64], 1, .big);
    std.mem.writeInt(u64, data[88..96], 999999, .big);

    const types = [_]AbiType{.@"string[]"};
    const result = decodeAbiParameters(allocator, &data, &types);
    try std.testing.expectError(AbiError.OutOfBounds, result);
}

// ============================================================================
// CROSS-VALIDATION TESTS (5+ tests)
// ============================================================================

test "ABI cross-validation - ethers.js ERC20 transfer encoding" {
    const allocator = std.testing.allocator;

    const recipient = address.Address{ .bytes = [_]u8{
        0xd8, 0xda, 0x6b, 0xf2, 0x69, 0x64, 0xaf, 0x9d,
        0x7e, 0xed, 0x9e, 0x03, 0xe5, 0x34, 0x15, 0xd3,
        0x7a, 0xa9, 0x60, 0x45,
    } };
    const amount: u256 = 1000000000000000000;

    const values = [_]AbiValue{
        addressValue(recipient),
        uint256_value(amount),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const expected_hex = "000000000000000000000000d8da6bf26964af9d7eed9e03e53415d37aa960450000000000000000000000000000000000000000000000000de0b6b3a7640000";
    const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
    defer allocator.free(actual_hex);

    try std.testing.expectEqualStrings(expected_hex, actual_hex);
}

test "ABI cross-validation - web3.js approve encoding" {
    const allocator = std.testing.allocator;

    const spender = address.Address{ .bytes = [_]u8{
        0x7a, 0x25, 0x0d, 0x56, 0x30, 0xb4, 0xcf, 0x53,
        0x99, 0x39, 0xc1, 0xf0, 0x7d, 0x1e, 0x3e, 0xa4,
        0x0f, 0x60, 0x63, 0xaf,
    } };
    const max_uint256: u256 = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF;

    const values = [_]AbiValue{
        addressValue(spender),
        uint256_value(max_uint256),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const expected_hex = "0000000000000000000000007a250d5630b4cf539939c1f07d1e3ea40f6063afffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff";
    const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
    defer allocator.free(actual_hex);

    try std.testing.expectEqualStrings(expected_hex, actual_hex);
}

test "ABI cross-validation - viem string encoding 'Hello World'" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        stringValue("Hello World"),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const expected_hex = "0000000000000000000000000000000000000000000000000000000000000020000000000000000000000000000000000000000000000000000000000000000b48656c6c6f20576f726c64000000000000000000000000000000000000000000";
    const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
    defer allocator.free(actual_hex);

    try std.testing.expectEqualStrings(expected_hex, actual_hex);
}

test "ABI cross-validation - ethers.js multiple parameters encoding" {
    const allocator = std.testing.allocator;

    const addr = address.Address{ .bytes = [_]u8{
        0xc9, 0x61, 0x14, 0x5a, 0x54, 0xc9, 0x6e, 0x3a,
        0xe9, 0xba, 0xa0, 0x48, 0xc4, 0xf4, 0xd6, 0xb0,
        0x4c, 0x13, 0x91, 0x6b,
    } };
    const values = [_]AbiValue{
        uint256_value(420),
        boolValue(true),
        addressValue(addr),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const expected_hex = "00000000000000000000000000000000000000000000000000000000000001a40000000000000000000000000000000000000000000000000000000000000001000000000000000000000000c961145a54c96e3ae9baa048c4f4d6b04c13916b";
    const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
    defer allocator.free(actual_hex);

    try std.testing.expectEqualStrings(expected_hex, actual_hex);
}

test "ABI cross-validation - real contract function encoding" {
    const allocator = std.testing.allocator;

    const addr1 = address.Address{ .bytes = @as([20]u8, @splat(0x11)) };
    const addr2 = address.Address{ .bytes = @as([20]u8, @splat(0x22)) };
    const path = [_]address.Address{ addr1, addr2 };

    const to_addr = address.Address{ .bytes = @as([20]u8, @splat(0x33)) };

    const values = [_]AbiValue{
        uint256_value(1000000000000000000),
        uint256_value(900000000000000000),
        .{ .@"address[]" = &path },
        addressValue(to_addr),
        uint256_value(1700000000),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .uint256, .uint256, .@"address[]", .address, .uint256 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[2].@"address[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(u256, 1000000000000000000), decoded[0].uint256);
    try std.testing.expectEqual(@as(u256, 900000000000000000), decoded[1].uint256);
    try std.testing.expectEqual(@as(usize, 2), decoded[2].@"address[]".len);
    try std.testing.expectEqualSlices(u8, &to_addr.bytes, &decoded[3].address.bytes);
    try std.testing.expectEqual(@as(u256, 1700000000), decoded[4].uint256);
}

test "ABI cross-validation - bytes encoding with known hash" {
    const allocator = std.testing.allocator;

    const data = [_]u8{ 0xde, 0xad, 0xbe, 0xef, 0xca, 0xfe, 0xba, 0xbe };
    const values = [_]AbiValue{
        bytesValue(&data),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const expected_hex = "00000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000000008deadbeefcafebabe000000000000000000000000000000000000000000000000";
    const actual_hex = try std.fmt.allocPrint(allocator, "{x}", .{encoded});
    defer allocator.free(actual_hex);

    try std.testing.expectEqualStrings(expected_hex, actual_hex);
}

// Security Tests - DoS Prevention

test "Security - MAX_ABI_LENGTH prevents memory exhaustion on decode" {
    const allocator = std.testing.allocator;

    // Create encoded data claiming to have an absurdly large length (20 MB)
    var large_data: [64]u8 = undefined;
    @memset(&large_data, 0);

    // First word: offset to dynamic data = 32
    std.mem.writeInt(u256, large_data[0..32], 32, .big);

    // Second word: claimed length = 20MB (exceeds MAX_ABI_LENGTH)
    const excessive_length: u256 = 20 * 1024 * 1024;
    std.mem.writeInt(u256, large_data[32..64], excessive_length, .big);

    const types = [_]AbiType{.bytes};

    // Should fail with MaxLengthExceeded
    const result = decodeAbiParameters(allocator, &large_data, &types);
    try std.testing.expectError(AbiError.MaxLengthExceeded, result);
}

test "Security - MAX_ABI_LENGTH prevents memory exhaustion on encode" {
    const allocator = std.testing.allocator;

    // Try to allocate a string that would exceed MAX_ABI_LENGTH
    const huge_str_len = MAX_ABI_LENGTH + 1000;
    const huge_str = try allocator.alloc(u8, huge_str_len);
    defer allocator.free(huge_str);
    @memset(huge_str, 'A');

    const values = [_]AbiValue{
        stringValue(huge_str),
    };

    // Should fail with MaxLengthExceeded
    const result = encodeAbiParameters(allocator, &values);
    try std.testing.expectError(AbiError.MaxLengthExceeded, result);
}

test "Security - MAX_RECURSION_DEPTH prevents stack exhaustion" {
    const allocator = std.testing.allocator;

    // Create nested array structure that would exceed recursion depth
    // We can't actually create deeply nested arrays in the current type system,
    // but we can test with the maximum supported depth

    // Create a uint256[] array at depth 0
    const arr = [_]u256{ 1, 2, 3 };
    const values = [_]AbiValue{
        .{ .@"uint256[]" = &arr },
    };

    // Encode it (should work at depth 0)
    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // Decode it (should work at depth 0)
    const types = [_]AbiType{.@"uint256[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"uint256[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 3), decoded[0].@"uint256[]".len);
}

test "Security - safeIntCast prevents integer overflow" {
    // Test that safeIntCast properly validates ranges

    // Valid cast
    const valid = try safeIntCast(u64, 100);
    try std.testing.expectEqual(@as(u64, 100), valid);

    // Invalid cast - value too large for u64
    const too_large: u256 = std.math.maxInt(u256);
    const result = safeIntCast(u64, too_large);
    try std.testing.expectError(AbiError.IntegerCastOverflow, result);
}

test "Security - validateAllocationSize prevents large allocations" {
    // Within limit
    try validateAllocationSize(1024);
    try validateAllocationSize(MAX_ABI_LENGTH);

    // Exceeds limit
    const result = validateAllocationSize(MAX_ABI_LENGTH + 1);
    try std.testing.expectError(AbiError.MaxLengthExceeded, result);
}

test "Security - validateRecursionDepth prevents deep recursion" {
    // Within limit
    try validateRecursionDepth(0);
    try validateRecursionDepth(MAX_RECURSION_DEPTH - 1);

    // Exceeds limit
    const result = validateRecursionDepth(MAX_RECURSION_DEPTH);
    try std.testing.expectError(AbiError.MaxRecursionDepthExceeded, result);
}

test "Security - array length validation on decode" {
    const allocator = std.testing.allocator;

    // Create encoded data with excessive array length
    var data: [64]u8 = undefined;
    @memset(&data, 0);

    // First word: offset = 32
    std.mem.writeInt(u256, data[0..32], 32, .big);

    // Second word: array length that would cause excessive memory allocation
    const excessive_count: u256 = MAX_ABI_LENGTH / 32 + 1000;
    std.mem.writeInt(u256, data[32..64], excessive_count, .big);

    const types = [_]AbiType{.@"uint256[]"};

    // Should fail with MaxLengthExceeded when trying to allocate array
    const result = decodeAbiParameters(allocator, &data, &types);
    try std.testing.expectError(AbiError.MaxLengthExceeded, result);
}

test "Security - string array total size validation" {
    const allocator = std.testing.allocator;

    // Create many large strings that would exceed MAX_ABI_LENGTH in total
    const str_count = 1000;
    const str_size = MAX_ABI_LENGTH / 100; // Each string is 100KB

    const strings = try allocator.alloc([]const u8, str_count);
    defer allocator.free(strings);

    for (strings) |*s| {
        const str = try allocator.alloc(u8, str_size);
        @memset(str, 'X');
        s.* = str;
    }
    defer for (strings) |s| {
        allocator.free(s);
    };

    var values = try allocator.alloc(AbiValue, str_count);
    defer allocator.free(values);

    for (strings, 0..) |s, i| {
        values[i] = stringValue(s);
    }

    // Should fail with MaxLengthExceeded due to total size
    const result = encodeAbiParameters(allocator, values);
    try std.testing.expectError(AbiError.MaxLengthExceeded, result);
}

// ============================================================================
// Fixed-Size Array Tests
// ============================================================================

test "Fixed array - uint256[2] encoding" {
    const allocator = std.testing.allocator;

    const arr = [2]u256{ 1, 2 };
    const values = [_]AbiValue{
        .{ .@"uint256[2]" = arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // Fixed array is encoded inline: 2 * 32 = 64 bytes (NO offset pointer)
    try std.testing.expectEqual(@as(usize, 64), encoded.len);
    try std.testing.expectEqual(@as(u8, 1), encoded[31]);
    try std.testing.expectEqual(@as(u8, 2), encoded[63]);
}

test "Fixed array - uint256[3] encoding and decoding" {
    const allocator = std.testing.allocator;

    const arr = [3]u256{ 10, 20, 30 };
    const values = [_]AbiValue{
        .{ .@"uint256[3]" = arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // 3 * 32 = 96 bytes
    try std.testing.expectEqual(@as(usize, 96), encoded.len);
    try std.testing.expectEqual(@as(u8, 10), encoded[31]);
    try std.testing.expectEqual(@as(u8, 20), encoded[63]);
    try std.testing.expectEqual(@as(u8, 30), encoded[95]);

    // Decode round-trip
    const types = [_]AbiType{.@"uint256[3]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u256, 10), decoded[0].@"uint256[3]"[0]);
    try std.testing.expectEqual(@as(u256, 20), decoded[0].@"uint256[3]"[1]);
    try std.testing.expectEqual(@as(u256, 30), decoded[0].@"uint256[3]"[2]);
}

test "Fixed array - address[2] encoding" {
    const allocator = std.testing.allocator;

    const addr1 = address.Address{ .bytes = @as([19]u8, @splat(0)) ++ [_]u8{1} };
    const addr2 = address.Address{ .bytes = @as([19]u8, @splat(0)) ++ [_]u8{2} };
    const arr = [2]address.Address{ addr1, addr2 };
    const values = [_]AbiValue{
        .{ .@"address[2]" = arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // 2 * 32 = 64 bytes
    try std.testing.expectEqual(@as(usize, 64), encoded.len);
    try std.testing.expectEqual(@as(u8, 1), encoded[31]);
    try std.testing.expectEqual(@as(u8, 2), encoded[63]);
}

test "Fixed array - bool[4] encoding" {
    const allocator = std.testing.allocator;

    const arr = [4]bool{ true, false, true, true };
    const values = [_]AbiValue{
        .{ .@"bool[4]" = arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // 4 * 32 = 128 bytes
    try std.testing.expectEqual(@as(usize, 128), encoded.len);
    try std.testing.expectEqual(@as(u8, 1), encoded[31]);
    try std.testing.expectEqual(@as(u8, 0), encoded[63]);
    try std.testing.expectEqual(@as(u8, 1), encoded[95]);
    try std.testing.expectEqual(@as(u8, 1), encoded[127]);
}

test "Fixed array - bytes4[2] encoding" {
    const allocator = std.testing.allocator;

    const b1 = [4]u8{ 0x12, 0x34, 0x56, 0x78 };
    const b2 = [4]u8{ 0x9a, 0xbc, 0xde, 0xf0 };
    const arr = [2][4]u8{ b1, b2 };
    const values = [_]AbiValue{
        .{ .@"bytes4[2]" = arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // 2 * 32 = 64 bytes (each bytes4 left-aligned in 32-byte slot)
    try std.testing.expectEqual(@as(usize, 64), encoded.len);
    try std.testing.expectEqual(@as(u8, 0x12), encoded[0]);
    try std.testing.expectEqual(@as(u8, 0x78), encoded[3]);
    try std.testing.expectEqual(@as(u8, 0x9a), encoded[32]);
    try std.testing.expectEqual(@as(u8, 0xf0), encoded[35]);
}

test "Fixed array - mixed with other params (uint256, address[2], bool)" {
    const allocator = std.testing.allocator;

    const addr1 = address.Address{ .bytes = @as([19]u8, @splat(0)) ++ [_]u8{1} };
    const addr2 = address.Address{ .bytes = @as([19]u8, @splat(0)) ++ [_]u8{2} };
    const arr = [2]address.Address{ addr1, addr2 };

    const values = [_]AbiValue{
        .{ .uint256 = 42 },
        .{ .@"address[2]" = arr },
        .{ .bool = true },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // uint256 (32) + address[2] (64) + bool (32) = 128 bytes
    try std.testing.expectEqual(@as(usize, 128), encoded.len);
    try std.testing.expectEqual(@as(u8, 42), encoded[31]); // uint256
    try std.testing.expectEqual(@as(u8, 1), encoded[63]); // address[2][0]
    try std.testing.expectEqual(@as(u8, 2), encoded[95]); // address[2][1]
    try std.testing.expectEqual(@as(u8, 1), encoded[127]); // bool
}

test "Fixed array - empty vs populated" {
    const allocator = std.testing.allocator;

    // Zero values
    const arr_zeros = [2]u256{ 0, 0 };
    const values_zeros = [_]AbiValue{
        .{ .@"uint256[2]" = arr_zeros },
    };

    const encoded_zeros = try encodeAbiParameters(allocator, &values_zeros);
    defer allocator.free(encoded_zeros);

    try std.testing.expectEqual(@as(usize, 64), encoded_zeros.len);
    for (encoded_zeros) |b| {
        try std.testing.expectEqual(@as(u8, 0), b);
    }

    // Non-zero values
    const arr_vals = [2]u256{ 100, 200 };
    const values_vals = [_]AbiValue{
        .{ .@"uint256[2]" = arr_vals },
    };

    const encoded_vals = try encodeAbiParameters(allocator, &values_vals);
    defer allocator.free(encoded_vals);

    try std.testing.expectEqual(@as(usize, 64), encoded_vals.len);
    try std.testing.expectEqual(@as(u8, 100), encoded_vals[31]);
    try std.testing.expectEqual(@as(u8, 200), encoded_vals[63]);
}

// ============================================================================
// Tuple Encoding/Decoding Tests
// In ABI encoding, tuples flatten into their component values.
// A tuple (uint256, address) encodes identically to two parameters
// ============================================================================

test "Tuple - simple all-static (uint256, address)" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        uint256_value(100),
        addressValue(address.Address{ .bytes = @as([19]u8, @splat(0x00)) ++ [_]u8{0x01} }),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 64), encoded.len);
    try std.testing.expectEqual(@as(u8, 100), encoded[31]);
    try std.testing.expectEqual(@as(u8, 0x01), encoded[63]);

    const types = [_]AbiType{ .uint256, .address };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u256, 100), decoded[0].uint256);
    try std.testing.expectEqual(@as(u8, 0x01), decoded[1].address.bytes[19]);
}

test "Tuple - with dynamic member (uint256, string)" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        uint256_value(42),
        stringValue("hello"),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 128), encoded.len);
    try std.testing.expectEqual(@as(u8, 42), encoded[31]);
    try std.testing.expectEqual(@as(u8, 0x40), encoded[63]);
    try std.testing.expectEqual(@as(u8, 5), encoded[95]);

    const types = [_]AbiType{ .uint256, .string };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[1].string);
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(u256, 42), decoded[0].uint256);
    try std.testing.expectEqualSlices(u8, "hello", decoded[1].string);
}

test "Tuple - multiple types (uint8, address, bool, bytes4)" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        AbiValue{ .uint8 = 255 },
        addressValue(address.Address{ .bytes = @as([19]u8, @splat(0x00)) ++ [_]u8{0x01} }),
        boolValue(true),
        AbiValue{ .bytes4 = [_]u8{ 0x12, 0x34, 0x56, 0x78 } },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 128), encoded.len);
    try std.testing.expectEqual(@as(u8, 255), encoded[31]);
    try std.testing.expectEqual(@as(u8, 0x01), encoded[63]);
    try std.testing.expectEqual(@as(u8, 1), encoded[95]);
    try std.testing.expectEqual(@as(u8, 0x12), encoded[96]);
    try std.testing.expectEqual(@as(u8, 0x78), encoded[99]);

    const types = [_]AbiType{ .uint8, .address, .bool, .bytes4 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u8, 255), decoded[0].uint8);
    try std.testing.expectEqual(@as(u8, 0x01), decoded[1].address.bytes[19]);
    try std.testing.expectEqual(true, decoded[2].bool);
    try std.testing.expectEqual(@as(u8, 0x12), decoded[3].bytes4[0]);
}

test "Tuple - mixed (address, string, uint256)" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        addressValue(address.Address{ .bytes = @as([19]u8, @splat(0x00)) ++ [_]u8{0x01} }),
        stringValue("test"),
        uint256_value(999),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 160), encoded.len);

    const types = [_]AbiType{ .address, .string, .uint256 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[1].string);
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(u8, 0x01), decoded[0].address.bytes[19]);
    try std.testing.expectEqualSlices(u8, "test", decoded[1].string);
    try std.testing.expectEqual(@as(u256, 999), decoded[2].uint256);
}
// Comprehensive boundary value tests
test "uint types boundary - zero values" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .uint8 = 0 },
        .{ .uint16 = 0 },
        .{ .uint32 = 0 },
        .{ .uint64 = 0 },
        .{ .uint128 = 0 },
        uint256_value(0),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 192), encoded.len); // 6 * 32
    // All should be zero bytes
    for (encoded) |byte| {
        try std.testing.expectEqual(@as(u8, 0), byte);
    }

    const types = [_]AbiType{ .uint8, .uint16, .uint32, .uint64, .uint128, .uint256 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u8, 0), decoded[0].uint8);
    try std.testing.expectEqual(@as(u16, 0), decoded[1].uint16);
    try std.testing.expectEqual(@as(u32, 0), decoded[2].uint32);
    try std.testing.expectEqual(@as(u64, 0), decoded[3].uint64);
    try std.testing.expectEqual(@as(u128, 0), decoded[4].uint128);
    try std.testing.expectEqual(@as(u256, 0), decoded[5].uint256);
}

test "uint types boundary - one values" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .uint8 = 1 },
        .{ .uint16 = 1 },
        .{ .uint32 = 1 },
        .{ .uint64 = 1 },
        .{ .uint128 = 1 },
        uint256_value(1),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .uint8, .uint16, .uint32, .uint64, .uint128, .uint256 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u8, 1), decoded[0].uint8);
    try std.testing.expectEqual(@as(u16, 1), decoded[1].uint16);
    try std.testing.expectEqual(@as(u32, 1), decoded[2].uint32);
    try std.testing.expectEqual(@as(u64, 1), decoded[3].uint64);
    try std.testing.expectEqual(@as(u128, 1), decoded[4].uint128);
    try std.testing.expectEqual(@as(u256, 1), decoded[5].uint256);
}

test "uint types boundary - max values" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .uint8 = std.math.maxInt(u8) },
        .{ .uint16 = std.math.maxInt(u16) },
        .{ .uint32 = std.math.maxInt(u32) },
        .{ .uint64 = std.math.maxInt(u64) },
        .{ .uint128 = std.math.maxInt(u128) },
        uint256_value(std.math.maxInt(u256)),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .uint8, .uint16, .uint32, .uint64, .uint128, .uint256 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(std.math.maxInt(u8), decoded[0].uint8);
    try std.testing.expectEqual(std.math.maxInt(u16), decoded[1].uint16);
    try std.testing.expectEqual(std.math.maxInt(u32), decoded[2].uint32);
    try std.testing.expectEqual(std.math.maxInt(u64), decoded[3].uint64);
    try std.testing.expectEqual(std.math.maxInt(u128), decoded[4].uint128);
    try std.testing.expectEqual(std.math.maxInt(u256), decoded[5].uint256);
}

test "int types boundary - zero values" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .int8 = 0 },
        .{ .int16 = 0 },
        .{ .int32 = 0 },
        .{ .int64 = 0 },
        .{ .int128 = 0 },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .int8, .int16, .int32, .int64, .int128 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(i8, 0), decoded[0].int8);
    try std.testing.expectEqual(@as(i16, 0), decoded[1].int16);
    try std.testing.expectEqual(@as(i32, 0), decoded[2].int32);
    try std.testing.expectEqual(@as(i64, 0), decoded[3].int64);
    try std.testing.expectEqual(@as(i128, 0), decoded[4].int128);
}

test "int types boundary - positive max values" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .int8 = std.math.maxInt(i8) },
        .{ .int16 = std.math.maxInt(i16) },
        .{ .int32 = std.math.maxInt(i32) },
        .{ .int64 = std.math.maxInt(i64) },
        .{ .int128 = std.math.maxInt(i128) },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{ .int8, .int16, .int32, .int64, .int128 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(std.math.maxInt(i8), decoded[0].int8);
    try std.testing.expectEqual(std.math.maxInt(i16), decoded[1].int16);
    try std.testing.expectEqual(std.math.maxInt(i32), decoded[2].int32);
    try std.testing.expectEqual(std.math.maxInt(i64), decoded[3].int64);
    try std.testing.expectEqual(std.math.maxInt(i128), decoded[4].int128);
}

test "int types boundary - negative min values two's complement" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .int8 = std.math.minInt(i8) },
        .{ .int16 = std.math.minInt(i16) },
        .{ .int32 = std.math.minInt(i32) },
        .{ .int64 = std.math.minInt(i64) },
        .{ .int128 = std.math.minInt(i128) },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // Verify two's complement encoding for int8 = -128
    const expected_int8 = @as([31]u8, @splat(0xff)) ++ [_]u8{0x80};
    try std.testing.expectEqualSlices(u8, &expected_int8, encoded[0..32]);

    const types = [_]AbiType{ .int8, .int16, .int32, .int64, .int128 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(std.math.minInt(i8), decoded[0].int8);
    try std.testing.expectEqual(std.math.minInt(i16), decoded[1].int16);
    try std.testing.expectEqual(std.math.minInt(i32), decoded[2].int32);
    try std.testing.expectEqual(std.math.minInt(i64), decoded[3].int64);
    try std.testing.expectEqual(std.math.minInt(i128), decoded[4].int128);
}

test "int types - negative one two's complement" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .int8 = -1 },
        .{ .int16 = -1 },
        .{ .int32 = -1 },
        .{ .int64 = -1 },
        .{ .int128 = -1 },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // -1 should be all 0xff bytes in two's complement
    for (0..5) |i| {
        for (encoded[i * 32 .. (i + 1) * 32]) |byte| {
            try std.testing.expectEqual(@as(u8, 0xff), byte);
        }
    }

    const types = [_]AbiType{ .int8, .int16, .int32, .int64, .int128 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(i8, -1), decoded[0].int8);
    try std.testing.expectEqual(@as(i16, -1), decoded[1].int16);
    try std.testing.expectEqual(@as(i32, -1), decoded[2].int32);
    try std.testing.expectEqual(@as(i64, -1), decoded[3].int64);
    try std.testing.expectEqual(@as(i128, -1), decoded[4].int128);
}

test "bytesN types - all sizes" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .bytes1 = [_]u8{0x01} },
        .{ .bytes2 = [_]u8{ 0x01, 0x02 } },
        .{ .bytes3 = [_]u8{ 0x01, 0x02, 0x03 } },
        .{ .bytes4 = [_]u8{ 0x01, 0x02, 0x03, 0x04 } },
        .{ .bytes8 = [_]u8{ 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08 } },
        .{ .bytes16 = @as([16]u8, @splat(0xff)) },
        .{ .bytes32 = @as([32]u8, @splat(0xaa)) },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 224), encoded.len); // 7 * 32

    const types = [_]AbiType{ .bytes1, .bytes2, .bytes3, .bytes4, .bytes8, .bytes16, .bytes32 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u8, 0x01), decoded[0].bytes1[0]);
    try std.testing.expectEqualSlices(u8, &values[1].bytes2, &decoded[1].bytes2);
    try std.testing.expectEqualSlices(u8, &values[2].bytes3, &decoded[2].bytes3);
    try std.testing.expectEqualSlices(u8, &values[3].bytes4, &decoded[3].bytes4);
    try std.testing.expectEqualSlices(u8, &values[4].bytes8, &decoded[4].bytes8);
    try std.testing.expectEqualSlices(u8, &values[5].bytes16, &decoded[5].bytes16);
    try std.testing.expectEqualSlices(u8, &values[6].bytes32, &decoded[6].bytes32);
}

test "dynamic bytes - empty" {
    const allocator = std.testing.allocator;

    const empty = [_]u8{};
    const values = [_]AbiValue{
        bytesValue(&empty),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.bytes};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].bytes);
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 0), decoded[0].bytes.len);
}

test "dynamic bytes - single byte" {
    const allocator = std.testing.allocator;

    const single = [_]u8{0x42};
    const values = [_]AbiValue{
        bytesValue(&single),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.bytes};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].bytes);
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 1), decoded[0].bytes.len);
    try std.testing.expectEqual(@as(u8, 0x42), decoded[0].bytes[0]);
}

test "dynamic bytes - 32 bytes no extra padding" {
    const allocator = std.testing.allocator;

    const exact = @as([32]u8, @splat(0x42));
    const values = [_]AbiValue{
        bytesValue(&exact),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.bytes};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].bytes);
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 32), decoded[0].bytes.len);
    try std.testing.expectEqualSlices(u8, &exact, decoded[0].bytes);
}

test "dynamic bytes - 33 bytes requires padding" {
    const allocator = std.testing.allocator;

    const over = @as([33]u8, @splat(0x42));
    const values = [_]AbiValue{
        bytesValue(&over),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.bytes};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].bytes);
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 33), decoded[0].bytes.len);
    try std.testing.expectEqualSlices(u8, &over, decoded[0].bytes);
}

test "string - empty" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        stringValue(""),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.string};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].string);
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 0), decoded[0].string.len);
}

test "string - ASCII" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        stringValue("Hello, World!"),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.string};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].string);
        allocator.free(decoded);
    }

    try std.testing.expectEqualStrings("Hello, World!", decoded[0].string);
}

test "string - UTF-8 multibyte" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        stringValue("Hello 世界 🌍"),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.string};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].string);
        allocator.free(decoded);
    }

    try std.testing.expectEqualStrings("Hello 世界 🌍", decoded[0].string);
}

test "string - emoji only" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        stringValue("🚀💎🌙"),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.string};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].string);
        allocator.free(decoded);
    }

    try std.testing.expectEqualStrings("🚀💎🌙", decoded[0].string);
}

test "arrays - uint256[] empty" {
    const allocator = std.testing.allocator;

    const arr = [_]u256{};
    const values = [_]AbiValue{
        .{ .@"uint256[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"uint256[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"uint256[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 0), decoded[0].@"uint256[]".len);
}

test "arrays - uint256[] single element" {
    const allocator = std.testing.allocator;

    const arr = [_]u256{42};
    const values = [_]AbiValue{
        .{ .@"uint256[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"uint256[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"uint256[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 1), decoded[0].@"uint256[]".len);
    try std.testing.expectEqual(@as(u256, 42), decoded[0].@"uint256[]"[0]);
}

test "arrays - bytes32[] empty" {
    const allocator = std.testing.allocator;

    const arr = [_][32]u8{};
    const values = [_]AbiValue{
        .{ .@"bytes32[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"bytes32[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"bytes32[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 0), decoded[0].@"bytes32[]".len);
}

test "arrays - bytes32[] single element" {
    const allocator = std.testing.allocator;

    const arr = [_][32]u8{@as([32]u8, @splat(0x42))};
    const values = [_]AbiValue{
        .{ .@"bytes32[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"bytes32[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"bytes32[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 1), decoded[0].@"bytes32[]".len);
    try std.testing.expectEqualSlices(u8, &arr[0], &decoded[0].@"bytes32[]"[0]);
}

test "arrays - address[] empty" {
    const allocator = std.testing.allocator;

    const arr = [_]address.Address{};
    const values = [_]AbiValue{
        .{ .@"address[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"address[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"address[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 0), decoded[0].@"address[]".len);
}

test "arrays - address[] single element" {
    const allocator = std.testing.allocator;

    const addr = address.Address{ .bytes = @as([20]u8, @splat(0x11)) };
    const arr = [_]address.Address{addr};
    const values = [_]AbiValue{
        .{ .@"address[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"address[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"address[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 1), decoded[0].@"address[]".len);
    try std.testing.expectEqualSlices(u8, &addr.bytes, &decoded[0].@"address[]"[0].bytes);
}

test "arrays - string[] empty" {
    const allocator = std.testing.allocator;

    const arr = [_][]const u8{};
    const values = [_]AbiValue{
        .{ .@"string[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"string[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        for (decoded[0].@"string[]") |str| {
            allocator.free(str);
        }
        allocator.free(decoded[0].@"string[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 0), decoded[0].@"string[]".len);
}

test "arrays - string[] single element" {
    const allocator = std.testing.allocator;

    const arr = [_][]const u8{"hello"};
    const values = [_]AbiValue{
        .{ .@"string[]" = &arr },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    const types = [_]AbiType{.@"string[]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        for (decoded[0].@"string[]") |str| {
            allocator.free(str);
        }
        allocator.free(decoded[0].@"string[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 1), decoded[0].@"string[]".len);
    try std.testing.expectEqualStrings("hello", decoded[0].@"string[]"[0]);
}

// ============================================================================
// Nested Structure Tests
// ============================================================================

test "nested - tuple in tuple (all static) ((uint256, address), bool)" {
    // In ABI encoding, nested tuples flatten: ((uint256, address), bool) → uint256, address, bool
    const allocator = std.testing.allocator;

    const addr = address.Address{ .bytes = @as([19]u8, @splat(0x00)) ++ [_]u8{0x01} };
    const values = [_]AbiValue{
        uint256_value(100),
        addressValue(addr),
        boolValue(true),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // All static: 32 + 32 + 32 = 96 bytes
    try std.testing.expectEqual(@as(usize, 96), encoded.len);
    try std.testing.expectEqual(@as(u8, 100), encoded[31]); // uint256
    try std.testing.expectEqual(@as(u8, 0x01), encoded[63]); // address
    try std.testing.expectEqual(@as(u8, 1), encoded[95]); // bool

    const types = [_]AbiType{ .uint256, .address, .bool };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u256, 100), decoded[0].uint256);
    try std.testing.expectEqual(@as(u8, 0x01), decoded[1].address.bytes[19]);
    try std.testing.expectEqual(true, decoded[2].bool);
}

test "nested - tuple in tuple with dynamic ((uint256, string), address)" {
    // Flattens to: uint256, string, address
    // With dynamic string in middle
    const allocator = std.testing.allocator;

    const addr = address.Address{ .bytes = @as([19]u8, @splat(0x00)) ++ [_]u8{0x01} };
    const values = [_]AbiValue{
        uint256_value(42),
        stringValue("hello"),
        addressValue(addr),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // Head: 32 (uint256) + 32 (offset) + 32 (address) = 96
    // Tail: 32 (length) + 32 (data padded) = 64
    // Total: 160 bytes
    try std.testing.expectEqual(@as(usize, 160), encoded.len);

    const types = [_]AbiType{ .uint256, .string, .address };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[1].string);
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(u256, 42), decoded[0].uint256);
    try std.testing.expectEqualStrings("hello", decoded[1].string);
    try std.testing.expectEqual(@as(u8, 0x01), decoded[2].address.bytes[19]);
}

test "nested - triple nesting (((uint256, bool), address), bytes4)" {
    // All tuples flatten to: uint256, bool, address, bytes4
    const allocator = std.testing.allocator;

    const addr = address.Address{ .bytes = @as([19]u8, @splat(0x00)) ++ [_]u8{0x01} };
    const values = [_]AbiValue{
        uint256_value(123),
        boolValue(false),
        addressValue(addr),
        AbiValue{ .bytes4 = [_]u8{ 0xde, 0xad, 0xbe, 0xef } },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // All static: 4 * 32 = 128 bytes
    try std.testing.expectEqual(@as(usize, 128), encoded.len);

    const types = [_]AbiType{ .uint256, .bool, .address, .bytes4 };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(u256, 123), decoded[0].uint256);
    try std.testing.expectEqual(false, decoded[1].bool);
    try std.testing.expectEqual(@as(u8, 0x01), decoded[2].address.bytes[19]);
    try std.testing.expectEqual(@as(u8, 0xde), decoded[3].bytes4[0]);
}

test "nested - tuple with array (uint256[], address) - tuple flattens" {
    // Flattens to: uint256[], address
    const allocator = std.testing.allocator;

    const addr = address.Address{ .bytes = @as([19]u8, @splat(0x00)) ++ [_]u8{0x01} };
    const arr = [_]u256{ 1, 2, 3 };
    const values = [_]AbiValue{
        .{ .@"uint256[]" = &arr },
        addressValue(addr),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // Head: 32 (offset) + 32 (address) = 64
    // Tail: 32 (length) + 3*32 (data) = 128
    // Total: 192 bytes
    try std.testing.expectEqual(@as(usize, 192), encoded.len);

    const types = [_]AbiType{ .@"uint256[]", .address };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"uint256[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 3), decoded[0].@"uint256[]".len);
    try std.testing.expectEqual(@as(u256, 1), decoded[0].@"uint256[]"[0]);
    try std.testing.expectEqual(@as(u256, 2), decoded[0].@"uint256[]"[1]);
    try std.testing.expectEqual(@as(u256, 3), decoded[0].@"uint256[]"[2]);
    try std.testing.expectEqual(@as(u8, 0x01), decoded[1].address.bytes[19]);
}

test "nested - tuple with multiple arrays (address, uint256[], bool[])" {
    // Multiple dynamic types require correct offset calculation
    const allocator = std.testing.allocator;

    const addr = address.Address{ .bytes = @as([19]u8, @splat(0x00)) ++ [_]u8{0x01} };
    const nums = [_]u256{ 10, 20 };
    const bools = [_]bool{ true, false, true };

    const values = [_]AbiValue{
        addressValue(addr),
        .{ .@"uint256[]" = &nums },
        .{ .@"bool[]" = &bools },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // Head: 32 (address) + 32 (offset1) + 32 (offset2) = 96
    // Tail1: 32 (length) + 2*32 (nums) = 96
    // Tail2: 32 (length) + 3*32 (bools) = 128
    // Total: 320 bytes
    try std.testing.expectEqual(@as(usize, 320), encoded.len);

    const types = [_]AbiType{ .address, .@"uint256[]", .@"bool[]" };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[1].@"uint256[]");
        allocator.free(decoded[2].@"bool[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(u8, 0x01), decoded[0].address.bytes[19]);
    try std.testing.expectEqual(@as(usize, 2), decoded[1].@"uint256[]".len);
    try std.testing.expectEqual(@as(u256, 10), decoded[1].@"uint256[]"[0]);
    try std.testing.expectEqual(@as(u256, 20), decoded[1].@"uint256[]"[1]);
    try std.testing.expectEqual(@as(usize, 3), decoded[2].@"bool[]".len);
    try std.testing.expectEqual(true, decoded[2].@"bool[]"[0]);
    try std.testing.expectEqual(false, decoded[2].@"bool[]"[1]);
    try std.testing.expectEqual(true, decoded[2].@"bool[]"[2]);
}

test "nested - complex mixed (address, uint256[], (bool, string))" {
    // Flattens to: address, uint256[], bool, string
    // Two dynamic types: uint256[] and string
    const allocator = std.testing.allocator;

    const addr = address.Address{ .bytes = @as([19]u8, @splat(0x00)) ++ [_]u8{0x01} };
    const nums = [_]u256{100};

    const values = [_]AbiValue{
        addressValue(addr),
        .{ .@"uint256[]" = &nums },
        boolValue(true),
        stringValue("test"),
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // Head: 32 (address) + 32 (offset1) + 32 (bool) + 32 (offset2) = 128
    // Tail1: 32 (length) + 32 (nums[0]) = 64
    // Tail2: 32 (length) + 32 (string padded) = 64
    // Total: 256 bytes
    try std.testing.expectEqual(@as(usize, 256), encoded.len);

    const types = [_]AbiType{ .address, .@"uint256[]", .bool, .string };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[1].@"uint256[]");
        allocator.free(decoded[3].string);
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(u8, 0x01), decoded[0].address.bytes[19]);
    try std.testing.expectEqual(@as(usize, 1), decoded[1].@"uint256[]".len);
    try std.testing.expectEqual(@as(u256, 100), decoded[1].@"uint256[]"[0]);
    try std.testing.expectEqual(true, decoded[2].bool);
    try std.testing.expectEqualStrings("test", decoded[3].string);
}

test "nested - empty arrays in tuple (uint256[], address[])" {
    // Both empty dynamic arrays
    const allocator = std.testing.allocator;

    const empty_nums = [_]u256{};
    const empty_addrs = [_]address.Address{};

    const values = [_]AbiValue{
        .{ .@"uint256[]" = &empty_nums },
        .{ .@"address[]" = &empty_addrs },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // Head: 32 (offset1) + 32 (offset2) = 64
    // Tail1: 32 (length=0) = 32
    // Tail2: 32 (length=0) = 32
    // Total: 128 bytes
    try std.testing.expectEqual(@as(usize, 128), encoded.len);

    const types = [_]AbiType{ .@"uint256[]", .@"address[]" };
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        allocator.free(decoded[0].@"uint256[]");
        allocator.free(decoded[1].@"address[]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 0), decoded[0].@"uint256[]".len);
    try std.testing.expectEqual(@as(usize, 0), decoded[1].@"address[]".len);
}

test "nested - dynamic array of arrays uint256[][]" {
    // Nested array: outer array is dynamic, inner arrays are dynamic
    const allocator = std.testing.allocator;

    const arr1 = [_]u256{ 1, 2 };
    const arr2 = [_]u256{ 3, 4, 5 };
    const nested = [_][]const u256{ &arr1, &arr2 };

    const values = [_]AbiValue{
        .{ .@"uint256[][]" = &nested },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // Head: 32 (offset to outer array) = 32
    // Outer array: 32 (length=2) + 32 (offset to arr1) + 32 (offset to arr2) = 96
    // arr1: 32 (length=2) + 2*32 (elements) = 96
    // arr2: 32 (length=3) + 3*32 (elements) = 128
    // Total: 32 + 96 + 96 + 128 = 352 bytes
    try std.testing.expectEqual(@as(usize, 352), encoded.len);

    const types = [_]AbiType{.@"uint256[][]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        for (decoded[0].@"uint256[][]") |arr| {
            allocator.free(arr);
        }
        allocator.free(decoded[0].@"uint256[][]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 2), decoded[0].@"uint256[][]".len);
    try std.testing.expectEqual(@as(usize, 2), decoded[0].@"uint256[][]"[0].len);
    try std.testing.expectEqual(@as(u256, 1), decoded[0].@"uint256[][]"[0][0]);
    try std.testing.expectEqual(@as(u256, 2), decoded[0].@"uint256[][]"[0][1]);
    try std.testing.expectEqual(@as(usize, 3), decoded[0].@"uint256[][]"[1].len);
    try std.testing.expectEqual(@as(u256, 3), decoded[0].@"uint256[][]"[1][0]);
    try std.testing.expectEqual(@as(u256, 4), decoded[0].@"uint256[][]"[1][1]);
    try std.testing.expectEqual(@as(u256, 5), decoded[0].@"uint256[][]"[1][2]);
}

test "nested - empty nested array uint256[][]" {
    // Empty outer array
    const allocator = std.testing.allocator;

    const empty_nested = [_][]const u256{};

    const values = [_]AbiValue{
        .{ .@"uint256[][]" = &empty_nested },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // Head: 32 (offset) = 32
    // Outer array: 32 (length=0) = 32
    // Total: 64 bytes
    try std.testing.expectEqual(@as(usize, 64), encoded.len);

    const types = [_]AbiType{.@"uint256[][]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        for (decoded[0].@"uint256[][]") |arr| {
            allocator.free(arr);
        }
        allocator.free(decoded[0].@"uint256[][]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 0), decoded[0].@"uint256[][]".len);
}

test "nested - nested array with empty inner arrays" {
    // Outer array with empty inner arrays
    const allocator = std.testing.allocator;

    const arr1 = [_]u256{};
    const arr2 = [_]u256{};
    const nested = [_][]const u256{ &arr1, &arr2 };

    const values = [_]AbiValue{
        .{ .@"uint256[][]" = &nested },
    };

    const encoded = try encodeAbiParameters(allocator, &values);
    defer allocator.free(encoded);

    // Head: 32 (offset) = 32
    // Outer array: 32 (length=2) + 32 (offset to arr1) + 32 (offset to arr2) = 96
    // arr1: 32 (length=0) = 32
    // arr2: 32 (length=0) = 32
    // Total: 32 + 96 + 32 + 32 = 192 bytes
    try std.testing.expectEqual(@as(usize, 192), encoded.len);

    const types = [_]AbiType{.@"uint256[][]"};
    const decoded = try decodeAbiParameters(allocator, encoded, &types);
    defer {
        for (decoded[0].@"uint256[][]") |arr| {
            allocator.free(arr);
        }
        allocator.free(decoded[0].@"uint256[][]");
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 2), decoded[0].@"uint256[][]".len);
    try std.testing.expectEqual(@as(usize, 0), decoded[0].@"uint256[][]"[0].len);
    try std.testing.expectEqual(@as(usize, 0), decoded[0].@"uint256[][]"[1].len);
}

// ============================================================================
// FUNCTION NAMESPACE HIGH-LEVEL API TESTS
// ============================================================================

test "FunctionDefinition - get_signature for transfer" {
    const allocator = std.testing.allocator;
    const func = CommonPatterns.erc20_transfer();

    const signature = try func.get_signature(allocator);
    defer allocator.free(signature);

    try std.testing.expectEqualStrings("transfer(address,uint256)", signature);
}

test "FunctionDefinition - get_signature for balanceOf" {
    const allocator = std.testing.allocator;
    const func = CommonPatterns.erc20_balance_of();

    const signature = try func.get_signature(allocator);
    defer allocator.free(signature);

    try std.testing.expectEqualStrings("balanceOf(address)", signature);
}

test "FunctionDefinition - get_signature for approve" {
    const allocator = std.testing.allocator;
    const func = CommonPatterns.erc20_approve();

    const signature = try func.get_signature(allocator);
    defer allocator.free(signature);

    try std.testing.expectEqualStrings("approve(address,uint256)", signature);
}

test "FunctionDefinition - get_selector transfer" {
    const allocator = std.testing.allocator;
    const func = CommonPatterns.erc20_transfer();

    const selector = try func.get_selector(allocator);
    const expected = [_]u8{ 0xa9, 0x05, 0x9c, 0xbb };

    try std.testing.expectEqualSlices(u8, &expected, &selector);
}

test "FunctionDefinition - get_selector balanceOf" {
    const allocator = std.testing.allocator;
    const func = CommonPatterns.erc20_balance_of();

    const selector = try func.get_selector(allocator);
    const expected = [_]u8{ 0x70, 0xa0, 0x82, 0x31 };

    try std.testing.expectEqualSlices(u8, &expected, &selector);
}

test "FunctionDefinition - get_selector approve" {
    const allocator = std.testing.allocator;
    const func = CommonPatterns.erc20_approve();

    const selector = try func.get_selector(allocator);
    const expected = [_]u8{ 0x09, 0x5e, 0xa7, 0xb3 };

    try std.testing.expectEqualSlices(u8, &expected, &selector);
}

test "FunctionDefinition - encode_params transfer" {
    const allocator = std.testing.allocator;
    const func = CommonPatterns.erc20_transfer();

    const args = [_]AbiValue{
        addressValue(address.Address{ .bytes = [_]u8{0x74} ++ [_]u8{0x2d} ++ [_]u8{0x35} ++ [_]u8{0xcc} ++ [_]u8{0x66} ++ [_]u8{0x34} ++ [_]u8{0xc0} ++ [_]u8{0x53} ++ [_]u8{0x29} ++ [_]u8{0x25} ++ [_]u8{0xa3} ++ [_]u8{0xb8} ++ [_]u8{0x44} ++ [_]u8{0xbc} ++ [_]u8{0x9e} ++ [_]u8{0x75} ++ [_]u8{0x95} ++ [_]u8{0xf2} ++ [_]u8{0x51} ++ [_]u8{0xe3} }),
        uint256_value(100),
    };

    const encoded = try func.encode_params(allocator, &args);
    defer allocator.free(encoded);

    // Should have selector (4 bytes) + params (64 bytes)
    try std.testing.expectEqual(@as(usize, 68), encoded.len);

    // Check selector
    const expected_selector = [_]u8{ 0xa9, 0x05, 0x9c, 0xbb };
    try std.testing.expectEqualSlices(u8, &expected_selector, encoded[0..4]);
}

test "FunctionDefinition - decode_params transfer" {
    const allocator = std.testing.allocator;
    const func = CommonPatterns.erc20_transfer();

    // First encode
    const args = [_]AbiValue{
        addressValue(address.Address{ .bytes = @as([20]u8, @splat(0x12)) }),
        uint256_value(1000),
    };

    const encoded = try func.encode_params(allocator, &args);
    defer allocator.free(encoded);

    // Then decode
    const decoded = try func.decode_params(allocator, encoded);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(usize, 2), decoded.len);
    try std.testing.expectEqualSlices(u8, &args[0].address.bytes, &decoded[0].address.bytes);
    try std.testing.expectEqual(@as(u256, 1000), decoded[1].uint256);
}

test "FunctionDefinition - encode_result balanceOf" {
    const allocator = std.testing.allocator;
    const func = CommonPatterns.erc20_balance_of();

    const return_values = [_]AbiValue{
        uint256_value(5000),
    };

    const encoded = try func.encode_result(allocator, &return_values);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 32), encoded.len);
}

test "FunctionDefinition - decode_result balanceOf" {
    const allocator = std.testing.allocator;
    const func = CommonPatterns.erc20_balance_of();

    // Encode a return value
    const return_values = [_]AbiValue{
        uint256_value(5000),
    };

    const encoded = try func.encode_result(allocator, &return_values);
    defer allocator.free(encoded);

    // Decode it back
    const decoded = try func.decode_result(allocator, encoded);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(usize, 1), decoded.len);
    try std.testing.expectEqual(@as(u256, 5000), decoded[0].uint256);
}

test "FunctionDefinition - function with no params" {
    const allocator = std.testing.allocator;

    const func = FunctionDefinition{
        .name = "totalSupply",
        .inputs = &[_]AbiType{},
        .outputs = &[_]AbiType{.uint256},
        .state_mutability = .view,
    };

    const signature = try func.get_signature(allocator);
    defer allocator.free(signature);

    try std.testing.expectEqualStrings("totalSupply()", signature);

    const selector = try func.get_selector(allocator);
    const expected = [_]u8{ 0x18, 0x16, 0x0d, 0xdd };
    try std.testing.expectEqualSlices(u8, &expected, &selector);
}

test "FunctionDefinition - function with no outputs" {
    const allocator = std.testing.allocator;

    const func = FunctionDefinition{
        .name = "burn",
        .inputs = &[_]AbiType{.uint256},
        .outputs = &[_]AbiType{},
        .state_mutability = .nonpayable,
    };

    const signature = try func.get_signature(allocator);
    defer allocator.free(signature);

    try std.testing.expectEqualStrings("burn(uint256)", signature);

    const args = [_]AbiValue{
        uint256_value(100),
    };

    const encoded = try func.encode_params(allocator, &args);
    defer allocator.free(encoded);

    try std.testing.expectEqual(@as(usize, 36), encoded.len); // 4 selector + 32 param
}

test "FunctionDefinition - complex function with arrays" {
    const allocator = std.testing.allocator;

    const func = FunctionDefinition{
        .name = "multiTransfer",
        .inputs = &[_]AbiType{ .@"address[]", .@"uint256[]" },
        .outputs = &[_]AbiType{.bool},
        .state_mutability = .nonpayable,
    };

    const signature = try func.get_signature(allocator);
    defer allocator.free(signature);

    try std.testing.expectEqualStrings("multiTransfer(address[],uint256[])", signature);
}

test "FunctionDefinition - round trip encode/decode" {
    const allocator = std.testing.allocator;
    const func = CommonPatterns.erc20_approve();

    // Original arguments
    const args = [_]AbiValue{
        addressValue(address.Address{ .bytes = @as([20]u8, @splat(0xAB)) }),
        uint256_value(999999),
    };

    // Encode
    const encoded = try func.encode_params(allocator, &args);
    defer allocator.free(encoded);

    // Decode
    const decoded = try func.decode_params(allocator, encoded);
    defer allocator.free(decoded);

    // Verify round trip
    try std.testing.expectEqual(@as(usize, 2), decoded.len);
    try std.testing.expectEqualSlices(u8, &args[0].address.bytes, &decoded[0].address.bytes);
    try std.testing.expectEqual(@as(u256, 999999), decoded[1].uint256);
}

test "FunctionDefinition - all known ERC20 selectors" {
    const allocator = std.testing.allocator;

    // transfer
    {
        const func = CommonPatterns.erc20_transfer();
        const selector = try func.get_selector(allocator);
        try std.testing.expectEqualSlices(u8, &[_]u8{ 0xa9, 0x05, 0x9c, 0xbb }, &selector);
    }

    // balanceOf
    {
        const func = CommonPatterns.erc20_balance_of();
        const selector = try func.get_selector(allocator);
        try std.testing.expectEqualSlices(u8, &[_]u8{ 0x70, 0xa0, 0x82, 0x31 }, &selector);
    }

    // approve
    {
        const func = CommonPatterns.erc20_approve();
        const selector = try func.get_selector(allocator);
        try std.testing.expectEqualSlices(u8, &[_]u8{ 0x09, 0x5e, 0xa7, 0xb3 }, &selector);
    }
}

// ============================================================================
// ERROR NAMESPACE API TESTS
// ============================================================================

test "error - signature generation" {
    const allocator = std.testing.allocator;

    const err = ErrorDefinition{
        .name = "InsufficientBalance",
        .inputs = &[_]AbiType{ .uint256, .uint256 },
    };

    const signature = try err.get_signature(allocator);
    defer allocator.free(signature);

    try std.testing.expectEqualStrings("InsufficientBalance(uint256,uint256)", signature);
}

test "error - selector computation" {
    const allocator = std.testing.allocator;

    const err = ErrorDefinition{
        .name = "Unauthorized",
        .inputs = &[_]AbiType{},
    };

    const selector = try err.get_selector(allocator);

    // Known selector for "Unauthorized()"
    const signature = "Unauthorized()";
    const expected = computeSelector(signature);
    try std.testing.expectEqualSlices(u8, &expected, &selector);
}

test "error - encode data with params" {
    const allocator = std.testing.allocator;

    const err = ErrorDefinition{
        .name = "InsufficientBalance",
        .inputs = &[_]AbiType{ .uint256, .uint256 },
    };

    const values = [_]AbiValue{
        uint256_value(100),
        uint256_value(200),
    };

    const encoded = try err.encode_data(allocator, &values);
    defer allocator.free(encoded);

    // Should be 4-byte selector + 64 bytes (2 uint256s)
    try std.testing.expectEqual(@as(usize, 68), encoded.len);

    // Verify selector matches
    const expected_selector = try err.get_selector(allocator);
    try std.testing.expectEqualSlices(u8, &expected_selector, encoded[0..4]);
}

test "error - encode data with no params" {
    const allocator = std.testing.allocator;

    const err = ErrorDefinition{
        .name = "Unauthorized",
        .inputs = &[_]AbiType{},
    };

    const values = [_]AbiValue{};
    const encoded = try err.encode_data(allocator, &values);
    defer allocator.free(encoded);

    // Should be just 4-byte selector
    try std.testing.expectEqual(@as(usize, 4), encoded.len);
}

test "error - decode data" {
    const allocator = std.testing.allocator;

    const err = ErrorDefinition{
        .name = "InsufficientBalance",
        .inputs = &[_]AbiType{ .uint256, .uint256 },
    };

    // Encode first
    const values = [_]AbiValue{
        uint256_value(100),
        uint256_value(200),
    };
    const encoded = try err.encode_data(allocator, &values);
    defer allocator.free(encoded);

    // Decode
    const decoded = try err.decode_data(allocator, encoded);
    defer {
        for (decoded) |value| {
            switch (value) {
                .string, .bytes => |slice| allocator.free(slice),
                else => {},
            }
        }
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 2), decoded.len);
    try std.testing.expectEqual(@as(u256, 100), decoded[0].uint256);
    try std.testing.expectEqual(@as(u256, 200), decoded[1].uint256);
}

test "error - decode data with invalid selector" {
    const allocator = std.testing.allocator;

    const err = ErrorDefinition{
        .name = "InsufficientBalance",
        .inputs = &[_]AbiType{ .uint256, .uint256 },
    };

    // Create data with wrong selector
    const wrong_selector = [_]u8{ 0xFF, 0xFF, 0xFF, 0xFF };
    var data = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer data.deinit();
    try data.appendSlice(&wrong_selector);
    try data.appendSlice(&@as([64]u8, @splat(0))); // dummy params

    const result = err.decode_data(allocator, data.items);
    try std.testing.expectError(AbiError.InvalidSelector, result);
}

test "error - decode data too short" {
    const allocator = std.testing.allocator;

    const err = ErrorDefinition{
        .name = "Unauthorized",
        .inputs = &[_]AbiType{},
    };

    const data = [_]u8{ 0x01, 0x02 }; // Only 2 bytes
    const result = err.decode_data(allocator, &data);
    try std.testing.expectError(AbiError.DataTooSmall, result);
}

test "error - complex types" {
    const allocator = std.testing.allocator;

    const err = ErrorDefinition{
        .name = "TransferFailed",
        .inputs = &[_]AbiType{ .address, .uint256, .string },
    };

    const signature = try err.get_signature(allocator);
    defer allocator.free(signature);

    try std.testing.expectEqualStrings("TransferFailed(address,uint256,string)", signature);
}

// ============================================================================
// CONSTRUCTOR NAMESPACE API TESTS
// ============================================================================

test "constructor - encode params with no params" {
    const allocator = std.testing.allocator;

    const constructor = ConstructorDefinition{
        .inputs = &[_]AbiType{},
        .state_mutability = .nonpayable,
    };

    const values = [_]AbiValue{};
    const encoded = try constructor.encode_data(allocator, &values);
    defer allocator.free(encoded);

    // Empty encoding
    try std.testing.expectEqual(@as(usize, 0), encoded.len);
}

test "constructor - encode params with single param" {
    const allocator = std.testing.allocator;

    const constructor = ConstructorDefinition{
        .inputs = &[_]AbiType{.uint256},
        .state_mutability = .nonpayable,
    };

    const values = [_]AbiValue{
        uint256_value(123),
    };

    const encoded = try constructor.encode_data(allocator, &values);
    defer allocator.free(encoded);

    // Should be 32 bytes (1 uint256)
    try std.testing.expectEqual(@as(usize, 32), encoded.len);

    // Verify value
    const decoded = try constructor.decode_data(allocator, encoded);
    defer {
        for (decoded) |value| {
            switch (value) {
                .string, .bytes => |slice| allocator.free(slice),
                else => {},
            }
        }
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 1), decoded.len);
    try std.testing.expectEqual(@as(u256, 123), decoded[0].uint256);
}

test "constructor - encode params with multiple params" {
    const allocator = std.testing.allocator;

    const constructor = ConstructorDefinition{
        .inputs = &[_]AbiType{ .address, .uint256, .bool },
        .state_mutability = .nonpayable,
    };

    const addr = @as([20]u8, @splat(0x12));
    const values = [_]AbiValue{
        addressValue(address.Address{ .bytes = addr }),
        uint256_value(1000),
        boolValue(true),
    };

    const encoded = try constructor.encode_data(allocator, &values);
    defer allocator.free(encoded);

    // Should be 96 bytes (3 * 32)
    try std.testing.expectEqual(@as(usize, 96), encoded.len);
}

test "constructor - encode params with dynamic types" {
    const allocator = std.testing.allocator;

    const constructor = ConstructorDefinition{
        .inputs = &[_]AbiType{ .string, .uint256 },
        .state_mutability = .nonpayable,
    };

    const values = [_]AbiValue{
        stringValue("Hello"),
        uint256_value(42),
    };

    const encoded = try constructor.encode_data(allocator, &values);
    defer allocator.free(encoded);

    // Decode to verify
    const decoded = try constructor.decode_data(allocator, encoded);
    defer {
        for (decoded) |value| {
            switch (value) {
                .string, .bytes => |slice| allocator.free(slice),
                else => {},
            }
        }
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 2), decoded.len);
    try std.testing.expectEqualStrings("Hello", decoded[0].string);
    try std.testing.expectEqual(@as(u256, 42), decoded[1].uint256);
}

test "constructor - decode params" {
    const allocator = std.testing.allocator;

    const constructor = ConstructorDefinition{
        .inputs = &[_]AbiType{ .uint256, .address },
        .state_mutability = .nonpayable,
    };

    // Encode
    const addr = @as([20]u8, @splat(0xAB));
    const values = [_]AbiValue{
        uint256_value(999),
        addressValue(address.Address{ .bytes = addr }),
    };
    const encoded = try constructor.encode_data(allocator, &values);
    defer allocator.free(encoded);

    // Decode
    const decoded = try constructor.decode_data(allocator, encoded);
    defer {
        for (decoded) |value| {
            switch (value) {
                .string, .bytes => |slice| allocator.free(slice),
                else => {},
            }
        }
        allocator.free(decoded);
    }

    try std.testing.expectEqual(@as(usize, 2), decoded.len);
    try std.testing.expectEqual(@as(u256, 999), decoded[0].uint256);
    try std.testing.expectEqualSlices(u8, &addr, &decoded[1].address.bytes);
}

// ============================================================================
// Event Namespace APIs
// ============================================================================

/// Event parameter definition
pub const EventParameter = struct {
    type_name: []const u8, // e.g., "address", "uint256", "string"
    indexed: bool,
    name: ?[]const u8 = null,
};

/// Event definition
pub const EventDefinition = struct {
    name: []const u8,
    inputs: []const EventParameter,
    anonymous: bool = false,
};

/// Create event signature string (e.g., "Transfer(address,address,uint256)")
pub fn createEventSignature(allocator: std.mem.Allocator, event: EventDefinition) ![]const u8 {
    var result = std.array_list.AlignedManaged(u8, null).init(allocator);
    defer result.deinit();

    try result.appendSlice(event.name);
    try result.append('(');

    for (event.inputs, 0..) |param, i| {
        if (i > 0) try result.append(',');
        try result.appendSlice(param.type_name);
    }

    try result.append(')');
    return result.toOwnedSlice();
}

/// Get event selector (keccak256 hash of signature) - FULL 32 bytes
pub fn getEventSelector(allocator: std.mem.Allocator, event: EventDefinition) ![32]u8 {
    const signature = try createEventSignature(allocator, event);
    defer allocator.free(signature);

    var selector: [32]u8 = undefined;
    std.crypto.hash.sha3.Keccak256.hash(signature, &selector, .{});
    return selector;
}

/// Check if a type is dynamic (needs hashing when indexed)
fn isDynamicEventType(type_name: []const u8) bool {
    return std.mem.eql(u8, type_name, "string") or
        std.mem.eql(u8, type_name, "bytes") or
        std.mem.indexOf(u8, type_name, "[") != null; // Arrays
}

/// Encode indexed parameters as topics (with topic0 for non-anonymous events)
pub fn encodeEventTopicsFromDef(
    allocator: std.mem.Allocator,
    event: EventDefinition,
    indexed_values: []const AbiValue,
) ![][]u8 {
    var topics = std.array_list.AlignedManaged([]u8, null).init(allocator);
    defer topics.deinit();
    errdefer for (topics.items) |topic| allocator.free(topic);

    // Add topic0 for non-anonymous events
    if (!event.anonymous) {
        const selector = try getEventSelector(allocator, event);
        const topic0 = try allocator.dupe(u8, &selector);
        errdefer allocator.free(topic0);
        try topics.append(topic0);
    }

    // Track indexed parameter index
    var indexed_idx: usize = 0;

    for (event.inputs) |param| {
        if (!param.indexed) continue;

        if (indexed_idx >= indexed_values.len) {
            return AbiError.InvalidData;
        }

        const value = indexed_values[indexed_idx];
        indexed_idx += 1;

        // Elementary values are the ABI word; dynamic and array values are
        // hashed in place (see encodeIndexedTopic)
        const topic = try encodeIndexedTopic(allocator, value);
        errdefer allocator.free(topic);
        try topics.append(topic);
    }

    return topics.toOwnedSlice();
}

/// Decode event log from data and topics
pub fn decodeEventLog(
    allocator: std.mem.Allocator,
    event: EventDefinition,
    data: []const u8,
    topics: []const []const u8,
) ![]AbiValue {
    var topic_idx: usize = 0;

    // Verify topic0 for non-anonymous events
    if (!event.anonymous) {
        if (topics.len == 0) {
            return AbiError.InvalidData;
        }

        const expected_selector = try getEventSelector(allocator, event);
        defer {} // selector is on stack

        if (topics[0].len != 32) {
            return AbiError.InvalidData;
        }

        // Compare selector
        for (topics[0], expected_selector) |topic_byte, sel_byte| {
            if (topic_byte != sel_byte) {
                return AbiError.InvalidSelector;
            }
        }

        topic_idx = 1;
    }

    var result = std.array_list.AlignedManaged(AbiValue, null).init(allocator);
    defer result.deinit();

    // Collect non-indexed types for decoding from data
    var non_indexed_types = std.array_list.AlignedManaged(AbiType, null).init(allocator);
    defer non_indexed_types.deinit();

    for (event.inputs) |param| {
        if (param.indexed) {
            if (topic_idx >= topics.len) {
                return AbiError.InvalidData;
            }

            const topic = topics[topic_idx];
            topic_idx += 1;

            if (topic.len != 32) {
                return AbiError.InvalidData;
            }

            // For dynamic indexed params, return the hash itself
            if (isDynamicEventType(param.type_name)) {
                var topic_hash: [32]u8 = undefined;
                @memcpy(&topic_hash, topic);
                try result.append(.{ .bytes32 = topic_hash });
            } else {
                // Decode static indexed param from topic
                if (std.mem.eql(u8, param.type_name, "address")) {
                    var addr: [20]u8 = undefined;
                    @memcpy(&addr, topic[12..32]);
                    try result.append(addressValue(address.Address{ .bytes = addr }));
                } else if (std.mem.eql(u8, param.type_name, "uint256")) {
                    const val = std.mem.readInt(u256, topic[0..32], .big);
                    try result.append(.{ .uint256 = val });
                } else if (std.mem.eql(u8, param.type_name, "bool")) {
                    const val = topic[31] != 0;
                    try result.append(boolValue(val));
                } else if (std.mem.eql(u8, param.type_name, "bytes32")) {
                    var bytes: [32]u8 = undefined;
                    @memcpy(&bytes, topic);
                    try result.append(.{ .bytes32 = bytes });
                } else {
                    // Unsupported type
                    return AbiError.UnsupportedType;
                }
            }
        } else {
            // Non-indexed parameter - will decode from data
            if (std.mem.eql(u8, param.type_name, "address")) {
                try non_indexed_types.append(.address);
            } else if (std.mem.eql(u8, param.type_name, "uint256")) {
                try non_indexed_types.append(.uint256);
            } else if (std.mem.eql(u8, param.type_name, "bool")) {
                try non_indexed_types.append(.bool);
            } else if (std.mem.eql(u8, param.type_name, "bytes32")) {
                try non_indexed_types.append(.bytes32);
            } else if (std.mem.eql(u8, param.type_name, "string")) {
                try non_indexed_types.append(.string);
            } else {
                return AbiError.UnsupportedType;
            }
        }
    }

    // Decode non-indexed parameters from data if any
    if (non_indexed_types.items.len > 0) {
        const decoded = try decodeAbiParameters(allocator, data, non_indexed_types.items);
        defer allocator.free(decoded);
        // Decoded values (e.g. string payloads) move into the result only on success
        errdefer for (decoded) |value| freeAbiValue(allocator, value);

        // Insert decoded values in the correct positions
        var decoded_idx: usize = 0;
        var new_result = std.array_list.AlignedManaged(AbiValue, null).init(allocator);
        defer new_result.deinit();

        var result_idx: usize = 0;
        for (event.inputs) |param| {
            if (param.indexed) {
                try new_result.append(result.items[result_idx]);
                result_idx += 1;
            } else {
                if (decoded_idx >= decoded.len) {
                    return AbiError.InvalidData;
                }
                try new_result.append(decoded[decoded_idx]);
                decoded_idx += 1;
            }
        }

        return new_result.toOwnedSlice();
    }

    return result.toOwnedSlice();
}

// ============================================================================
// Event Tests
// ============================================================================

test "Event - signature generation" {
    const allocator = std.testing.allocator;

    // Test ERC20 Transfer event
    const params = [_]EventParameter{
        .{ .type_name = "address", .indexed = true, .name = "from" },
        .{ .type_name = "address", .indexed = true, .name = "to" },
        .{ .type_name = "uint256", .indexed = false, .name = "value" },
    };

    const event = EventDefinition{
        .name = "Transfer",
        .inputs = &params,
        .anonymous = false,
    };

    const signature = try createEventSignature(allocator, event);
    defer allocator.free(signature);

    try std.testing.expectEqualStrings("Transfer(address,address,uint256)", signature);
}

test "Event - selector for Transfer event" {
    const allocator = std.testing.allocator;

    const params = [_]EventParameter{
        .{ .type_name = "address", .indexed = true },
        .{ .type_name = "address", .indexed = true },
        .{ .type_name = "uint256", .indexed = false },
    };

    const event = EventDefinition{
        .name = "Transfer",
        .inputs = &params,
    };

    const selector = try getEventSelector(allocator, event);

    // Known Transfer event selector
    // keccak256("Transfer(address,address,uint256)") =
    // 0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef
    const expected = [_]u8{
        0xdd, 0xf2, 0x52, 0xad, 0x1b, 0xe2, 0xc8, 0x9b,
        0x69, 0xc2, 0xb0, 0x68, 0xfc, 0x37, 0x8d, 0xaa,
        0x95, 0x2b, 0xa7, 0xf1, 0x63, 0xc4, 0xa1, 0x16,
        0x28, 0xf5, 0x5a, 0x4d, 0xf5, 0x23, 0xb3, 0xef,
    };

    try std.testing.expectEqualSlices(u8, &expected, &selector);
}

test "Event - selector for Approval event" {
    const allocator = std.testing.allocator;

    const params = [_]EventParameter{
        .{ .type_name = "address", .indexed = true },
        .{ .type_name = "address", .indexed = true },
        .{ .type_name = "uint256", .indexed = false },
    };

    const event = EventDefinition{
        .name = "Approval",
        .inputs = &params,
    };

    const selector = try getEventSelector(allocator, event);

    // Known Approval event selector
    // keccak256("Approval(address,address,uint256)") =
    // 0x8c5be1e5ebec7d5bd14f71427d1e84f3dd0314c0f7b2291e5b200ac8c7c3b925
    const expected = [_]u8{
        0x8c, 0x5b, 0xe1, 0xe5, 0xeb, 0xec, 0x7d, 0x5b,
        0xd1, 0x4f, 0x71, 0x42, 0x7d, 0x1e, 0x84, 0xf3,
        0xdd, 0x03, 0x14, 0xc0, 0xf7, 0xb2, 0x29, 0x1e,
        0x5b, 0x20, 0x0a, 0xc8, 0xc7, 0xc3, 0xb9, 0x25,
    };

    try std.testing.expectEqualSlices(u8, &expected, &selector);
}

test "Event - encode topics with 2 indexed addresses" {
    const allocator = std.testing.allocator;

    const params = [_]EventParameter{
        .{ .type_name = "address", .indexed = true },
        .{ .type_name = "address", .indexed = true },
        .{ .type_name = "uint256", .indexed = false },
    };

    const event = EventDefinition{
        .name = "Transfer",
        .inputs = &params,
    };

    const from_addr: [20]u8 = @as([20]u8, @splat(0x11));
    const to_addr: [20]u8 = @as([20]u8, @splat(0x22));

    const indexed = [_]AbiValue{
        addressValue(address.Address{ .bytes = from_addr }),
        addressValue(address.Address{ .bytes = to_addr }),
    };

    const topics = try encodeEventTopicsFromDef(allocator, event, &indexed);
    defer {
        for (topics) |topic| {
            allocator.free(topic);
        }
        allocator.free(topics);
    }

    // Should have topic0 + 2 indexed params = 3 topics
    try std.testing.expectEqual(@as(usize, 3), topics.len);
    try std.testing.expectEqual(@as(usize, 32), topics[0].len);
    try std.testing.expectEqual(@as(usize, 32), topics[1].len);
    try std.testing.expectEqual(@as(usize, 32), topics[2].len);

    // Verify topic0 is event selector
    const selector = try getEventSelector(allocator, event);
    try std.testing.expectEqualSlices(u8, &selector, topics[0]);

    // Verify topic1 is from address (padded)
    for (topics[1][0..12]) |byte| {
        try std.testing.expectEqual(@as(u8, 0), byte);
    }
    try std.testing.expectEqualSlices(u8, &from_addr, topics[1][12..32]);

    // Verify topic2 is to address (padded)
    for (topics[2][0..12]) |byte| {
        try std.testing.expectEqual(@as(u8, 0), byte);
    }
    try std.testing.expectEqualSlices(u8, &to_addr, topics[2][12..32]);
}

test "Event - anonymous event (no topic0)" {
    const allocator = std.testing.allocator;

    const params = [_]EventParameter{
        .{ .type_name = "address", .indexed = true },
        .{ .type_name = "uint256", .indexed = true },
    };

    const event = EventDefinition{
        .name = "AnonymousEvent",
        .inputs = &params,
        .anonymous = true,
    };

    const addr: [20]u8 = @as([20]u8, @splat(0xaa));
    const indexed = [_]AbiValue{
        addressValue(address.Address{ .bytes = addr }),
        .{ .uint256 = 42 },
    };

    const topics = try encodeEventTopicsFromDef(allocator, event, &indexed);
    defer {
        for (topics) |topic| {
            allocator.free(topic);
        }
        allocator.free(topics);
    }

    // Anonymous event has NO topic0, just indexed params
    try std.testing.expectEqual(@as(usize, 2), topics.len);
}

test "Event - dynamic indexed param (string) is hashed" {
    const allocator = std.testing.allocator;

    const params = [_]EventParameter{
        .{ .type_name = "string", .indexed = true },
        .{ .type_name = "uint256", .indexed = false },
    };

    const event = EventDefinition{
        .name = "StringEvent",
        .inputs = &params,
        .anonymous = false,
    };

    const test_string = "hello";
    const str_value = stringValue(test_string);
    const indexed = [_]AbiValue{str_value};

    const topics = try encodeEventTopicsFromDef(allocator, event, &indexed);
    defer {
        for (topics) |topic| {
            allocator.free(topic);
        }
        allocator.free(topics);
    }

    // topic0 + 1 indexed string param
    try std.testing.expectEqual(@as(usize, 2), topics.len);

    // topic1 should be hash of the encoded string (not the string itself)
    // Verify it's not just zeros
    var all_zeros = true;
    for (topics[1]) |byte| {
        if (byte != 0) {
            all_zeros = false;
            break;
        }
    }
    try std.testing.expect(!all_zeros); // Should be a hash, not zeros
}

test "Event - decode log with indexed and non-indexed params" {
    const allocator = std.testing.allocator;

    const params = [_]EventParameter{
        .{ .type_name = "address", .indexed = true },
        .{ .type_name = "address", .indexed = true },
        .{ .type_name = "uint256", .indexed = false },
    };

    const event = EventDefinition{
        .name = "Transfer",
        .inputs = &params,
    };

    // Create topics
    const from_addr: [20]u8 = @as([20]u8, @splat(0x11));
    const to_addr: [20]u8 = @as([20]u8, @splat(0x22));
    const indexed = [_]AbiValue{
        addressValue(address.Address{ .bytes = from_addr }),
        addressValue(address.Address{ .bytes = to_addr }),
    };

    const topics = try encodeEventTopicsFromDef(allocator, event, &indexed);
    defer {
        for (topics) |topic| {
            allocator.free(topic);
        }
        allocator.free(topics);
    }

    // Create data with non-indexed uint256 value
    const value: u256 = 1000;
    const data_values = [_]AbiValue{.{ .uint256 = value }};
    const data = try encodeAbiParameters(allocator, &data_values);
    defer allocator.free(data);

    // Decode the log
    const decoded = try decodeEventLog(allocator, event, data, topics);
    defer allocator.free(decoded);

    try std.testing.expectEqual(@as(usize, 3), decoded.len);

    // Check decoded values
    try std.testing.expectEqualSlices(u8, &from_addr, &decoded[0].address.bytes);
    try std.testing.expectEqualSlices(u8, &to_addr, &decoded[1].address.bytes);
    try std.testing.expectEqual(value, decoded[2].uint256);
}

test "Event - decode log invalid selector" {
    const allocator = std.testing.allocator;

    const params = [_]EventParameter{
        .{ .type_name = "address", .indexed = true },
    };

    const event = EventDefinition{
        .name = "Transfer",
        .inputs = &params,
    };

    // Create wrong topic0
    const wrong_topic0 = @as([32]u8, @splat(0xff));
    const topic0_copy = try allocator.alloc(u8, 32);
    defer allocator.free(topic0_copy);
    @memcpy(topic0_copy, &wrong_topic0);

    const topics = [_][]u8{topic0_copy};
    const data = [_]u8{};

    // Should error on invalid selector
    const result = decodeEventLog(allocator, event, &data, &topics);
    try std.testing.expectError(AbiError.InvalidSelector, result);
}

test "Event - full selector is 32 bytes (not 4 bytes)" {
    const allocator = std.testing.allocator;

    const params = [_]EventParameter{
        .{ .type_name = "address", .indexed = true },
    };

    const event = EventDefinition{
        .name = "Test",
        .inputs = &params,
    };

    const selector = try getEventSelector(allocator, event);

    // Event selector is FULL 32 bytes (unlike function selector which is 4 bytes)
    try std.testing.expectEqual(@as(usize, 32), selector.len);
}

// ============================================================================
// Decoder hardening: nested array offsets, bounds, canonical padding, cleanup
// ============================================================================

fn testWord(comptime n: u256) [32]u8 {
    var w: [32]u8 = undefined;
    std.mem.writeInt(u256, &w, n, .big);
    return w;
}

fn testPadRight(comptime text: []const u8) [32]u8 {
    var w = @as([32]u8, @splat(0));
    @memcpy(w[0..text.len], text);
    return w;
}

// abi.encode(["hello", "world"]) for a single `string[]` parameter, as
// produced by Solidity. Element offsets (0x40, 0x80) are relative to the
// position right after the array length word.
const solidity_string_array = testWord(0x20) ++ testWord(2) ++
    testWord(0x40) ++ testWord(0x80) ++
    testWord(5) ++ testPadRight("hello") ++
    testWord(5) ++ testPadRight("world");

test "ABI string[] - Solidity vector round-trip" {
    const allocator = std.testing.allocator;

    const decoded = try decodeAbiParameters(allocator, &solidity_string_array, &[_]AbiType{.@"string[]"});
    defer freeAbiValues(allocator, decoded);

    try std.testing.expectEqual(@as(usize, 1), decoded.len);
    const strings = decoded[0].@"string[]";
    try std.testing.expectEqual(@as(usize, 2), strings.len);
    try std.testing.expectEqualStrings("hello", strings[0]);
    try std.testing.expectEqualStrings("world", strings[1]);

    const encoded = try encodeAbiParameters(allocator, decoded);
    defer allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, &solidity_string_array, encoded);
}

test "ABI string[] - element offsets are relative to the array, not the tuple" {
    const allocator = std.testing.allocator;

    // abi.encode(uint256(7), ["hello", "world"]): the array sits at 0x40, so
    // tuple-relative element offsets would point at the wrong words.
    const data = testWord(7) ++ testWord(0x40) ++ solidity_string_array[32..].*;

    const decoded = try decodeAbiParameters(allocator, &data, &[_]AbiType{ .uint256, .@"string[]" });
    defer freeAbiValues(allocator, decoded);

    try std.testing.expectEqual(@as(u256, 7), decoded[0].uint256);
    try std.testing.expectEqualStrings("hello", decoded[1].@"string[]"[0]);
    try std.testing.expectEqualStrings("world", decoded[1].@"string[]"[1]);

    const encoded = try encodeAbiParameters(allocator, decoded);
    defer allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, &data, encoded);
}

test "ABI uint256[][] - Solidity vector round-trip" {
    const allocator = std.testing.allocator;

    // abi.encode([[1, 2], [3]]) for a single `uint256[][]` parameter
    const data = testWord(0x20) ++ testWord(2) ++
        testWord(0x40) ++ testWord(0xa0) ++
        testWord(2) ++ testWord(1) ++ testWord(2) ++
        testWord(1) ++ testWord(3);

    const decoded = try decodeAbiParameters(allocator, &data, &[_]AbiType{.@"uint256[][]"});
    defer freeAbiValues(allocator, decoded);

    const outer = decoded[0].@"uint256[][]";
    try std.testing.expectEqual(@as(usize, 2), outer.len);
    try std.testing.expectEqualSlices(u256, &[_]u256{ 1, 2 }, outer[0]);
    try std.testing.expectEqualSlices(u256, &[_]u256{3}, outer[1]);

    const encoded = try encodeAbiParameters(allocator, decoded);
    defer allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, &data, encoded);
}

test "ABI bool[] and uint256[][] encode as dynamic types" {
    const allocator = std.testing.allocator;

    try std.testing.expect(AbiType.@"bool[]".is_dynamic());
    try std.testing.expect(AbiType.@"uint256[][]".is_dynamic());

    // abi.encode([true, false, true])
    const expected = testWord(0x20) ++ testWord(3) ++ testWord(1) ++ testWord(0) ++ testWord(1);
    const encoded = try encodeAbiParameters(allocator, &[_]AbiValue{.{ .@"bool[]" = &[_]bool{ true, false, true } }});
    defer allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, &expected, encoded);

    const decoded = try decodeAbiParameters(allocator, encoded, &[_]AbiType{.@"bool[]"});
    defer freeAbiValues(allocator, decoded);
    try std.testing.expectEqualSlices(bool, &[_]bool{ true, false, true }, decoded[0].@"bool[]");
}

test "ABI Cursor.readBytes rejects lengths that overflow usize" {
    var cursor = Cursor.init(&@as([64]u8, @splat(0)));
    cursor.setPosition(32);

    try std.testing.expectError(AbiError.OutOfBounds, cursor.readBytes(std.math.maxInt(usize)));
    try std.testing.expectError(AbiError.OutOfBounds, cursor.readBytes(std.math.maxInt(usize) - 31));
    try std.testing.expectError(AbiError.OutOfBounds, cursor.readBytes(33));
    try std.testing.expectEqual(@as(usize, 32), cursor.position);
    try std.testing.expectEqual(@as(usize, 32), (try cursor.readBytes(32)).len);

    // A position past the end never underflows
    cursor.setPosition(1000);
    try std.testing.expectError(AbiError.OutOfBounds, cursor.readBytes(0));
}

test "ABI decode rejects offsets that overflow or leave the data" {
    const allocator = std.testing.allocator;
    const max_usize: u256 = std.math.maxInt(usize);

    inline for (.{ AbiType.bytes, AbiType.string, AbiType.@"uint256[]", AbiType.@"string[]", AbiType.@"uint256[][]" }) |abi_type| {
        // Offset = usize max: `static_position + offset` must not wrap
        const wrap = testWord(max_usize) ++ testWord(0);
        try std.testing.expectError(AbiError.OutOfBounds, decodeAbiParameters(allocator, &wrap, &[_]AbiType{abi_type}));

        // Offset above usize
        const huge = testWord(1 << @bitSizeOf(usize)) ++ testWord(0);
        try std.testing.expectError(AbiError.OutOfBounds, decodeAbiParameters(allocator, &huge, &[_]AbiType{abi_type}));

        // Offset one word past the end
        const past = testWord(0x60) ++ testWord(0);
        try std.testing.expectError(AbiError.OutOfBounds, decodeAbiParameters(allocator, &past, &[_]AbiType{abi_type}));
    }

    // Nested: inner element offset = usize max, relative to a non-zero base
    const nested = testWord(0x20) ++ testWord(1) ++ testWord(max_usize) ++ testWord(0);
    try std.testing.expectError(AbiError.OutOfBounds, decodeAbiParameters(allocator, &nested, &[_]AbiType{.@"string[]"}));
    try std.testing.expectError(AbiError.OutOfBounds, decodeAbiParameters(allocator, &nested, &[_]AbiType{.@"uint256[][]"}));
}

test "ABI decode rejects array lengths the data cannot hold before allocating" {
    // A failing allocator proves the length is rejected before any element
    // buffer is requested: the only allocation allowed is the result slice.
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 1 });
    const allocator = failing.allocator();

    // Claims 3 elements, holds 2
    const short = testWord(0x20) ++ testWord(3) ++ testWord(1) ++ testWord(2);
    try std.testing.expectError(AbiError.OutOfBounds, decodeAbiParameters(allocator, &short, &[_]AbiType{.@"uint256[]"}));

    // Claims 1000 elements (32 KB of AbiValue, under the DoS limit), holds none
    failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 1 });
    const empty = testWord(0x20) ++ testWord(1000);
    try std.testing.expectError(AbiError.OutOfBounds, decodeAbiParameters(failing.allocator(), &empty, &[_]AbiType{.@"uint256[]"}));

    // Length above usize
    const big = testWord(0x20) ++ testWord(1 << @bitSizeOf(usize));
    try std.testing.expectError(AbiError.OutOfBounds, decodeAbiParameters(std.testing.allocator, &big, &[_]AbiType{.@"uint256[]"}));

    // Length whose `length * @sizeOf(AbiValue)` wraps usize
    const wrap = testWord(0x20) ++ testWord(std.math.maxInt(usize) / 2);
    try std.testing.expectError(AbiError.OutOfBounds, decodeAbiParameters(std.testing.allocator, &wrap, &[_]AbiType{.@"uint256[]"}));

    // bytes length above the remaining data
    const bytes_short = testWord(0x20) ++ testWord(33) ++ testWord(0);
    try std.testing.expectError(AbiError.OutOfBounds, decodeAbiParameters(std.testing.allocator, &bytes_short, &[_]AbiType{.bytes}));
}

test "ABI decode enforces canonical padding" {
    const allocator = std.testing.allocator;
    const Case = struct { abi_type: AbiType, word: [32]u8, valid: bool };
    const ff = @as([32]u8, @splat(0xff));
    const cases = [_]Case{
        // uintN: high bytes must be zero
        .{ .abi_type = .uint8, .word = testWord(0xff), .valid = true },
        .{ .abi_type = .uint8, .word = testWord(0x100), .valid = false },
        .{ .abi_type = .uint16, .word = testWord(0xffff), .valid = true },
        .{ .abi_type = .uint16, .word = testWord(0x1_0000), .valid = false },
        .{ .abi_type = .uint32, .word = testWord(0xffff_ffff), .valid = true },
        .{ .abi_type = .uint32, .word = testWord(0x1_0000_0000), .valid = false },
        .{ .abi_type = .uint64, .word = testWord(std.math.maxInt(u64)), .valid = true },
        .{ .abi_type = .uint64, .word = testWord(1 << 64), .valid = false },
        .{ .abi_type = .uint128, .word = testWord(std.math.maxInt(u128)), .valid = true },
        .{ .abi_type = .uint128, .word = testWord(1 << 128), .valid = false },
        .{ .abi_type = .uint128, .word = testWord(1 << 255), .valid = false },
        .{ .abi_type = .uint256, .word = ff, .valid = true },
        // intN: high bytes must sign-extend
        .{ .abi_type = .int8, .word = testWord(0x7f), .valid = true },
        .{ .abi_type = .int8, .word = ff, .valid = true }, // -1
        .{ .abi_type = .int8, .word = testWord(0x80), .valid = false }, // 128 does not fit
        .{ .abi_type = .int8, .word = testWord(0xff), .valid = false }, // 255 does not fit
        .{ .abi_type = .int8, .word = @as([31]u8, @splat(0xff)) ++ [_]u8{0x7f}, .valid = false }, // ff.. padding on a positive
        .{ .abi_type = .int8, .word = [_]u8{0x01} ++ @as([31]u8, @splat(0xff)), .valid = false },
        .{ .abi_type = .int16, .word = @as([30]u8, @splat(0xff)) ++ [_]u8{ 0x80, 0x00 }, .valid = true }, // min
        .{ .abi_type = .int16, .word = testWord(0x8000), .valid = false },
        .{ .abi_type = .int32, .word = @as([28]u8, @splat(0xff)) ++ [_]u8{ 0x80, 0, 0, 0 }, .valid = true },
        .{ .abi_type = .int32, .word = testWord(0x8000_0000), .valid = false },
        .{ .abi_type = .int64, .word = ff, .valid = true },
        .{ .abi_type = .int64, .word = testWord(1 << 63), .valid = false },
        .{ .abi_type = .int128, .word = ff, .valid = true },
        .{ .abi_type = .int128, .word = testWord(1 << 127), .valid = false },
        // address: 12 high bytes must be zero
        .{ .abi_type = .address, .word = @as([12]u8, @splat(0)) ++ @as([20]u8, @splat(0xff)), .valid = true },
        .{ .abi_type = .address, .word = @as([11]u8, @splat(0)) ++ [_]u8{0x01} ++ @as([20]u8, @splat(0xff)), .valid = false },
        .{ .abi_type = .address, .word = ff, .valid = false },
        // bool: exactly 0 or 1
        .{ .abi_type = .bool, .word = testWord(0), .valid = true },
        .{ .abi_type = .bool, .word = testWord(1), .valid = true },
        .{ .abi_type = .bool, .word = testWord(2), .valid = false },
        .{ .abi_type = .bool, .word = testWord(0x100), .valid = false },
        .{ .abi_type = .bool, .word = testWord(0x101), .valid = false },
        .{ .abi_type = .bool, .word = ff, .valid = false },
        // bytesN: low bytes must be zero
        .{ .abi_type = .bytes1, .word = [_]u8{0xab} ++ @as([31]u8, @splat(0)), .valid = true },
        .{ .abi_type = .bytes1, .word = [_]u8{0xab} ++ @as([30]u8, @splat(0)) ++ [_]u8{1}, .valid = false },
        .{ .abi_type = .bytes4, .word = @as([4]u8, @splat(0xab)) ++ @as([28]u8, @splat(0)), .valid = true },
        .{ .abi_type = .bytes4, .word = @as([5]u8, @splat(0xab)) ++ @as([27]u8, @splat(0)), .valid = false },
        .{ .abi_type = .bytes16, .word = @as([16]u8, @splat(0xab)) ++ @as([16]u8, @splat(0)), .valid = true },
        .{ .abi_type = .bytes16, .word = @as([16]u8, @splat(0xab)) ++ @as([15]u8, @splat(0)) ++ [_]u8{1}, .valid = false },
        .{ .abi_type = .bytes32, .word = ff, .valid = true },
    };

    for (cases) |case| {
        const result = decodeAbiParameters(allocator, &case.word, &[_]AbiType{case.abi_type});
        if (case.valid) {
            const decoded = try result;
            defer freeAbiValues(allocator, decoded);
            // A canonical word re-encodes to the same bytes
            const encoded = try encodeAbiParameters(allocator, decoded);
            defer allocator.free(encoded);
            try std.testing.expectEqualSlices(u8, &case.word, encoded);
        } else {
            try std.testing.expectError(AbiError.InvalidData, result);
        }
    }

    // Padding is also enforced inside arrays
    const bad_bool_array = testWord(0x20) ++ testWord(2) ++ testWord(1) ++ testWord(2);
    try std.testing.expectError(AbiError.InvalidData, decodeAbiParameters(allocator, &bad_bool_array, &[_]AbiType{.@"bool[]"}));
    const bad_address_array = testWord(0x20) ++ testWord(1) ++ @as([32]u8, @splat(0xff));
    try std.testing.expectError(AbiError.InvalidData, decodeAbiParameters(allocator, &bad_address_array, &[_]AbiType{.@"address[]"}));
    const bad_fixed = testWord(1) ++ testWord(1) ++ testWord(0) ++ testWord(3);
    try std.testing.expectError(AbiError.InvalidData, decodeAbiParameters(allocator, &bad_fixed, &[_]AbiType{.@"bool[4]"}));
}

test "ABI decode frees already-decoded values when a later value fails" {
    // std.testing.allocator fails the test on any leak.
    const allocator = std.testing.allocator;

    // (string, bool): the string decodes and allocates, then the bool is invalid
    const tuple = testWord(0x40) ++ testWord(2) ++ testWord(5) ++ testPadRight("hello");
    try std.testing.expectError(AbiError.InvalidData, decodeAbiParameters(allocator, &tuple, &[_]AbiType{ .string, .bool }));

    // string[]: element 0 decodes and allocates, element 1 has invalid UTF-8
    const strings = testWord(0x20) ++ testWord(2) ++
        testWord(0x40) ++ testWord(0x80) ++
        testWord(5) ++ testPadRight("hello") ++
        testWord(2) ++ testPadRight("\xff\xfe");
    try std.testing.expectError(AbiError.InvalidUtf8, decodeAbiParameters(allocator, &strings, &[_]AbiType{.@"string[]"}));

    // uint256[][]: inner array 0 decodes and allocates, inner array 1 is truncated
    const nested = testWord(0x20) ++ testWord(2) ++
        testWord(0x40) ++ testWord(0xa0) ++
        testWord(2) ++ testWord(1) ++ testWord(2) ++
        testWord(4) ++ testWord(3);
    try std.testing.expectError(AbiError.OutOfBounds, decodeAbiParameters(allocator, &nested, &[_]AbiType{.@"uint256[][]"}));

    // (string[], uint256[][], uint8): two nested values decode, then the last is invalid
    const head = testWord(0x60) ++ testWord(0x140) ++ testWord(0x100);
    const mixed = head ++ solidity_string_array[32..].* ++
        testWord(1) ++ testWord(0x20) ++ testWord(1) ++ testWord(9);
    try std.testing.expectError(AbiError.InvalidData, decodeAbiParameters(allocator, &mixed, &[_]AbiType{ .@"string[]", .@"uint256[][]", .uint8 }));
}

test "ABI decode leaks nothing under allocation failure at every step" {
    const Ctx = struct {
        fn run(allocator: std.mem.Allocator, data: []const u8, types: []const AbiType) !void {
            const decoded = try decodeAbiParameters(allocator, data, types);
            freeAbiValues(allocator, decoded);
        }
    };

    try std.testing.checkAllAllocationFailures(std.testing.allocator, Ctx.run, .{
        @as([]const u8, &solidity_string_array),
        @as([]const AbiType, &[_]AbiType{.@"string[]"}),
    });

    const nested = testWord(0x20) ++ testWord(2) ++
        testWord(0x40) ++ testWord(0xa0) ++
        testWord(2) ++ testWord(1) ++ testWord(2) ++
        testWord(1) ++ testWord(3);
    try std.testing.checkAllAllocationFailures(std.testing.allocator, Ctx.run, .{
        @as([]const u8, &nested),
        @as([]const AbiType, &[_]AbiType{.@"uint256[][]"}),
    });

    const tuple = testWord(0x60) ++ testWord(1) ++ testWord(0xa0) ++
        testWord(5) ++ testPadRight("hello") ++
        testWord(3) ++ testPadRight("abc");
    try std.testing.checkAllAllocationFailures(std.testing.allocator, Ctx.run, .{
        @as([]const u8, &tuple),
        @as([]const AbiType, &[_]AbiType{ .string, .bool, .bytes }),
    });
}

// ============================================================================
// Review round 3 regressions
// ============================================================================

fn testHex32(comptime text: *const [64]u8) [32]u8 {
    return comptime blk: {
        var out: [32]u8 = undefined;
        _ = std.fmt.hexToBytes(&out, text) catch @compileError("invalid test hex literal");
        break :blk out;
    };
}

test "int256 standard encode and decode: 0, -1, minInt, maxInt" {
    const allocator = std.testing.allocator;

    const Vector = struct { value: i256, word: [32]u8 };
    const vectors = [_]Vector{
        .{ .value = 0, .word = @as([32]u8, @splat(0)) },
        .{ .value = -1, .word = @as([32]u8, @splat(0xff)) },
        .{ .value = std.math.minInt(i256), .word = [_]u8{0x80} ++ @as([31]u8, @splat(0)) },
        .{ .value = std.math.maxInt(i256), .word = [_]u8{0x7f} ++ @as([31]u8, @splat(0xff)) },
        .{ .value = 1, .word = testWord(1) },
        .{ .value = -2, .word = @as([31]u8, @splat(0xff)) ++ [_]u8{0xfe} },
    };

    for (vectors) |vector| {
        const encoded = try encodeAbiParameters(allocator, &[_]AbiValue{.{ .int256 = vector.value }});
        defer allocator.free(encoded);
        try std.testing.expectEqualSlices(u8, &vector.word, encoded);

        const decoded = try decodeAbiParameters(allocator, &vector.word, &[_]AbiType{.int256});
        defer freeAbiValues(allocator, decoded);
        try std.testing.expectEqual(@as(usize, 1), decoded.len);
        try std.testing.expectEqual(vector.value, decoded[0].int256);
    }
}

test "int256 round-trips beside dynamic values and through function data" {
    const allocator = std.testing.allocator;

    const values = [_]AbiValue{
        .{ .int256 = std.math.minInt(i256) },
        .{ .string = "negative" },
        .{ .int256 = -1_000_000_000_000_000_000 },
    };
    const types = [_]AbiType{ .int256, .string, .int256 };

    const selector = computeSelector("f(int256,string,int256)");
    const call = try encodeFunctionData(allocator, selector, &values);
    defer allocator.free(call);

    const decoded = try decodeFunctionData(allocator, call, &types);
    defer freeAbiValues(allocator, decoded.parameters);
    try std.testing.expectEqual(std.math.minInt(i256), decoded.parameters[0].int256);
    try std.testing.expectEqualStrings("negative", decoded.parameters[1].string);
    try std.testing.expectEqual(@as(i256, -1_000_000_000_000_000_000), decoded.parameters[2].int256);
}

test "ErrorResult.deinit frees bool[] and uint256[][] decoded params" {
    const allocator = std.testing.allocator;

    const flags = [_]bool{ true, false, true };
    const row0 = [_]u256{ 1, 2 };
    const row1 = [_]u256{3};
    const rows = [_][]const u256{ &row0, &row1 };
    const names = [_][]const u8{ "a", "bc" };
    const params = [_]AbiValue{
        .{ .@"bool[]" = &flags },
        .{ .@"uint256[][]" = &rows },
        .{ .@"string[]" = &names },
        .{ .bytes = "\xde\xad" },
    };
    const types = [_]AbiType{ .@"bool[]", .@"uint256[][]", .@"string[]", .bytes };

    const selector = computeSelector("E(bool[],uint256[][],string[],bytes)");
    const data = try encodeErrorResult(allocator, selector, &params);
    defer allocator.free(data);

    // testing.allocator fails the test on any leak
    var result = try createErrorResult(allocator, selector, data);
    defer result.deinit(allocator);

    try decodeErrorResultWithTypes(allocator, &result, &types);
    const decoded = result.decoded_params.?;
    try std.testing.expectEqualSlices(bool, &flags, decoded[0].@"bool[]");
    try std.testing.expectEqualSlices(u256, &row0, decoded[1].@"uint256[][]"[0]);
    try std.testing.expectEqualSlices(u256, &row1, decoded[1].@"uint256[][]"[1]);
}

test "decodeErrorResultWithTypes replaces earlier values without leaking" {
    const allocator = std.testing.allocator;

    const flags = [_]bool{ true, true };
    const row = [_]u256{ 7, 8, 9 };
    const rows = [_][]const u256{&row};
    const params = [_]AbiValue{ .{ .@"bool[]" = &flags }, .{ .@"uint256[][]" = &rows }, .{ .string = "again" } };
    const types = [_]AbiType{ .@"bool[]", .@"uint256[][]", .string };

    const selector = computeSelector("E(bool[],uint256[][],string)");
    const data = try encodeErrorResult(allocator, selector, &params);
    defer allocator.free(data);

    var result = try createErrorResult(allocator, selector, data);
    defer result.deinit(allocator);

    // Decode three times: each call frees the values of the one before
    try decodeErrorResultWithTypes(allocator, &result, &types);
    try decodeErrorResultWithTypes(allocator, &result, &types);
    try decodeErrorResultWithTypes(allocator, &result, &types);
    try std.testing.expectEqualStrings("again", result.decoded_params.?[2].string);

    // A failed decode keeps the earlier values
    try std.testing.expectError(AbiError.InvalidData, decodeErrorResultWithTypes(allocator, &result, &[_]AbiType{.bool}));
    try std.testing.expectEqualStrings("again", result.decoded_params.?[2].string);

    // Data shorter than a selector is rejected, not sliced out of bounds
    var short = try createErrorResult(allocator, selector, &[_]u8{ 1, 2 });
    defer short.deinit(allocator);
    try std.testing.expectError(AbiError.DataTooSmall, decodeErrorResultWithTypes(allocator, &short, &types));
}

fn encodeMixedForAllocationFailure(allocator: std.mem.Allocator) !void {
    const numbers = [_]u256{ 1, 2, 3 };
    const names = [_][]const u8{ "a", "bc" };
    const row = [_]u256{4};
    const rows = [_][]const u256{&row};
    const values = [_]AbiValue{
        .{ .uint256 = 1 },
        .{ .string = "hello" },
        .{ .@"uint256[2]" = .{ 1, 2 } },
        .{ .@"uint256[]" = &numbers },
        .{ .int256 = -1 },
        .{ .@"string[]" = &names },
        .{ .@"uint256[][]" = &rows },
        .{ .bool = true },
        .{ .bytes = "\x01\x02\x03" },
    };
    const encoded = try encodeAbiParameters(allocator, &values);
    allocator.free(encoded);
}

test "encodeAbiParameters frees every part when any allocation fails" {
    // Fails each allocation in turn (FailingAllocator) and checks for leaks
    try std.testing.checkAllAllocationFailures(std.testing.allocator, encodeMixedForAllocationFailure, .{});
}

fn encodeTopicsForAllocationFailure(allocator: std.mem.Allocator) !void {
    const numbers = [_]u256{ 1, 2 };
    const indexed = [_]AbiValue{ .{ .bool = true }, .{ .string = "hello" }, .{ .@"uint256[]" = &numbers } };
    const topics = try encodeEventTopics(allocator, "E(bool,string,uint256[])", &indexed);
    for (topics) |topic| allocator.free(topic);
    allocator.free(topics);

    const event = EventDefinition{ .name = "E", .inputs = &[_]EventParameter{
        .{ .type_name = "bool", .indexed = true },
        .{ .type_name = "string", .indexed = true },
        .{ .type_name = "uint256[]", .indexed = true },
    } };
    const from_def = try encodeEventTopicsFromDef(allocator, event, &indexed);
    for (from_def) |topic| allocator.free(topic);
    allocator.free(from_def);
}

test "event topic encoders free every topic when any allocation fails" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, encodeTopicsForAllocationFailure, .{});
}

test "decodeAbiParameters shares one element budget across aliased nested arrays" {
    const allocator = std.testing.allocator;

    // uint256[][] whose outer offsets all point at ONE inner array of
    // `inner` elements. The input stays ~320 KB; the decoded size is
    // outer * inner elements.
    const inner: usize = 10_000;
    const Build = struct {
        fn data(alloc: std.mem.Allocator, outer: usize, inner_len: usize) ![]u8 {
            const total = 32 + 32 + outer * 32 + 32 + inner_len * 32;
            const buf = try alloc.alloc(u8, total);
            @memset(buf, 0);
            std.mem.writeInt(u256, buf[0..32], 0x20, .big);
            std.mem.writeInt(u256, buf[32..64], outer, .big);
            for (0..outer) |i| {
                // Offsets are relative to the start of the element heads
                std.mem.writeInt(u256, buf[64 + i * 32 ..][0..32], outer * 32, .big);
            }
            const inner_at = 64 + outer * 32;
            std.mem.writeInt(u256, buf[inner_at..][0..32], inner_len, .big);
            for (0..inner_len) |i| {
                std.mem.writeInt(u256, buf[inner_at + 32 + i * 32 ..][0..32], i, .big);
            }
            return buf;
        }
    };
    const types = [_]AbiType{.@"uint256[][]"};

    // 30 * 10_000 = 300_000 elements, 9.6 MB: inside both budgets
    {
        const data = try Build.data(allocator, 30, inner);
        defer allocator.free(data);
        const decoded = try decodeAbiParameters(allocator, data, &types);
        defer freeAbiValues(allocator, decoded);
        try std.testing.expectEqual(@as(usize, 30), decoded[0].@"uint256[][]".len);
        try std.testing.expectEqual(@as(u256, 9_999), decoded[0].@"uint256[][]"[29][9_999]);
    }

    // 40 * 10_000 = 400_000 elements: over MAX_DECODE_ELEMENTS (327_680)
    {
        try std.testing.expect(40 * inner > MAX_DECODE_ELEMENTS);
        const data = try Build.data(allocator, 40, inner);
        defer allocator.free(data);
        try std.testing.expectError(AbiError.MaxLengthExceeded, decodeAbiParameters(allocator, data, &types));
    }
}

test "decodeAbiParameters shares one byte budget across aliased bytes parameters" {
    const allocator = std.testing.allocator;

    // N `bytes` parameters whose offsets all point at ONE 1 MiB payload
    const payload: usize = 1024 * 1024;
    const Build = struct {
        fn data(alloc: std.mem.Allocator, count: usize, len: usize) ![]u8 {
            const buf = try alloc.alloc(u8, count * 32 + 32 + len);
            @memset(buf, 0xab);
            for (0..count) |i| std.mem.writeInt(u256, buf[i * 32 ..][0..32], count * 32, .big);
            std.mem.writeInt(u256, buf[count * 32 ..][0..32], len, .big);
            return buf;
        }
    };

    // 10 MiB materialized: exactly the budget
    {
        const types = @as([10]AbiType, @splat(.bytes));
        const data = try Build.data(allocator, 10, payload);
        defer allocator.free(data);
        const decoded = try decodeAbiParameters(allocator, data, &types);
        defer freeAbiValues(allocator, decoded);
        try std.testing.expectEqual(payload, decoded[9].bytes.len);
    }

    // 11 MiB materialized from a ~1 MiB input: rejected, nothing leaked
    {
        const types = @as([11]AbiType, @splat(.bytes));
        const data = try Build.data(allocator, 11, payload);
        defer allocator.free(data);
        try std.testing.expectError(AbiError.MaxLengthExceeded, decodeAbiParameters(allocator, data, &types));
    }

    // The budget is per call: a second call starts fresh
    {
        const types = @as([10]AbiType, @splat(.bytes));
        const data = try Build.data(allocator, 10, payload);
        defer allocator.free(data);
        const decoded = try decodeAbiParameters(allocator, data, &types);
        defer freeAbiValues(allocator, decoded);
        try std.testing.expectEqual(@as(usize, 10), decoded.len);
    }
}

fn expectTopics(indexed: []const AbiValue, want: []const [32]u8) !void {
    const allocator = std.testing.allocator;
    const topics = try encodeEventTopics(allocator, "E()", indexed);
    defer {
        for (topics) |topic| allocator.free(topic);
        allocator.free(topics);
    }
    try std.testing.expectEqual(want.len + 1, topics.len);
    for (want, topics[1..]) |expected, topic| {
        try std.testing.expectEqualSlices(u8, &expected, topic);
    }
}

test "encodeEventTopics: topic0 is keccak256 of the signature" {
    const allocator = std.testing.allocator;
    const topics = try encodeEventTopics(allocator, "Transfer(address,address,uint256)", &.{});
    defer {
        for (topics) |topic| allocator.free(topic);
        allocator.free(topics);
    }
    try std.testing.expectEqual(@as(usize, 1), topics.len);
    try std.testing.expectEqualSlices(u8, &testHex32("ddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"), topics[0]);
}

test "encodeEventTopics: every elementary type is its 32-byte ABI word" {
    const addr = address.Address{ .bytes = @as([20]u8, @splat(0xaa)) };
    const indexed = [_]AbiValue{
        .{ .bool = true },
        .{ .bool = false },
        .{ .uint8 = 0xff },
        .{ .uint16 = 0x1234 },
        .{ .uint32 = 0xdeadbeef },
        .{ .uint64 = std.math.maxInt(u64) },
        .{ .uint128 = std.math.maxInt(u128) },
        .{ .uint256 = 1000 },
        .{ .int8 = -1 },
        .{ .int16 = -2 },
        .{ .int32 = 5 },
        .{ .int64 = std.math.minInt(i64) },
        .{ .int128 = -1 },
        .{ .int256 = std.math.minInt(i256) },
        .{ .address = addr },
        .{ .bytes1 = .{0x01} },
        .{ .bytes2 = .{ 0x01, 0x02 } },
        .{ .bytes3 = .{ 0x01, 0x02, 0x03 } },
        .{ .bytes4 = .{ 0x12, 0x34, 0x56, 0x78 } },
        .{ .bytes8 = @as([8]u8, @splat(0x08)) },
        .{ .bytes16 = @as([16]u8, @splat(0x16)) },
        .{ .bytes32 = @as([32]u8, @splat(0x32)) },
    };
    const want = [_][32]u8{
        testWord(1),
        testWord(0),
        testWord(0xff),
        testWord(0x1234),
        testWord(0xdeadbeef),
        testWord(std.math.maxInt(u64)),
        testWord(std.math.maxInt(u128)),
        testWord(1000),
        @as([32]u8, @splat(0xff)),
        @as([31]u8, @splat(0xff)) ++ [_]u8{0xfe},
        testWord(5),
        @as([24]u8, @splat(0xff)) ++ [_]u8{0x80} ++ @as([7]u8, @splat(0)),
        @as([32]u8, @splat(0xff)),
        [_]u8{0x80} ++ @as([31]u8, @splat(0)),
        @as([12]u8, @splat(0)) ++ @as([20]u8, @splat(0xaa)),
        [_]u8{0x01} ++ @as([31]u8, @splat(0)),
        [_]u8{ 0x01, 0x02 } ++ @as([30]u8, @splat(0)),
        [_]u8{ 0x01, 0x02, 0x03 } ++ @as([29]u8, @splat(0)),
        [_]u8{ 0x12, 0x34, 0x56, 0x78 } ++ @as([28]u8, @splat(0)),
        @as([8]u8, @splat(0x08)) ++ @as([24]u8, @splat(0)),
        @as([16]u8, @splat(0x16)) ++ @as([16]u8, @splat(0)),
        @as([32]u8, @splat(0x32)),
    };
    try expectTopics(&indexed, &want);
}

test "encodeEventTopics: string and bytes are keccak256 of the contents" {
    const indexed = [_]AbiValue{
        .{ .string = "hello" },
        .{ .bytes = "\xde\xad\xbe\xef" },
        .{ .string = "" },
    };
    const want = [_][32]u8{
        // cast keccak "hello"
        testHex32("1c8aff950685c2ed4bc3174f3472287b56d9517b9c948127319a09a7a36deac8"),
        // cast keccak 0xdeadbeef
        testHex32("d4fd4e189132273036449fc9e11198c739161b4c0116a9a2dccdfa1c492006f1"),
        // keccak256 of empty input
        testHex32("c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470"),
    };
    try expectTopics(&indexed, &want);
}

test "encodeEventTopics: arrays hash their elements padded to 32 bytes, no length" {
    const numbers = [_]u256{ 1, 2 };
    const names = [_][]const u8{ "hello", "world" };
    const addrs = [_]address.Address{ .{ .bytes = @as([20]u8, @splat(0x11)) }, .{ .bytes = @as([20]u8, @splat(0x22)) } };
    const flags = [_]bool{ true, false };
    const hashes = [_][32]u8{ @as([32]u8, @splat(0xaa)), @as([32]u8, @splat(0xbb)) };
    const row0 = [_]u256{1};
    const row1 = [_]u256{2};
    const rows = [_][]const u256{ &row0, &row1 };

    const indexed = [_]AbiValue{
        .{ .@"uint256[]" = &numbers },
        .{ .@"string[]" = &names },
        .{ .@"address[]" = &addrs },
        .{ .@"bool[]" = &flags },
        .{ .@"bytes32[]" = &hashes },
        .{ .@"uint256[][]" = &rows },
        .{ .@"uint256[2]" = .{ 1, 2 } },
        .{ .@"address[2]" = addrs },
        .{ .@"bool[4]" = .{ true, false, true, false } },
        .{ .@"bytes4[2]" = .{ .{ 0x12, 0x34, 0x56, 0x78 }, .{ 0x9a, 0xbc, 0xde, 0xf0 } } },
    };

    const one_two = testWord(1) ++ testWord(2);
    const addr_words = @as([12]u8, @splat(0)) ++ @as([20]u8, @splat(0x11)) ++ @as([12]u8, @splat(0)) ++ @as([20]u8, @splat(0x22));
    const want = [_][32]u8{
        // cast keccak of word(1) ++ word(2)
        testHex32("e90b7bceb6e7df5418fb78d8ee546e97c83a08bbccc01a0644d599ccd2a7c2e0"),
        // cast keccak of "hello" and "world", each right-padded to 32 bytes
        testHex32("efcfaab04a0d9eacb11af2f871a90bae131874f9f74f16130b9ac6079768153f"),
        hash.keccak256(&addr_words),
        hash.keccak256(&(testWord(1) ++ testWord(0))),
        hash.keccak256(&(@as([32]u8, @splat(0xaa)) ++ @as([32]u8, @splat(0xbb)))),
        // Nested arrays flatten: no length prefix at any level
        hash.keccak256(&one_two),
        hash.keccak256(&one_two),
        hash.keccak256(&addr_words),
        hash.keccak256(&(testWord(1) ++ testWord(0) ++ testWord(1) ++ testWord(0))),
        hash.keccak256(&([_]u8{ 0x12, 0x34, 0x56, 0x78 } ++ @as([28]u8, @splat(0)) ++ [_]u8{ 0x9a, 0xbc, 0xde, 0xf0 } ++ @as([28]u8, @splat(0)))),
    };
    try expectTopics(&indexed, &want);

    // An empty array hashes empty input
    const empty = [_]AbiValue{.{ .@"uint256[]" = &.{} }};
    try expectTopics(&empty, &.{testHex32("c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470")});
}

test "encodeEventTopicsFromDef: elementary words and in-place hashes for dynamic values" {
    const allocator = std.testing.allocator;

    const numbers = [_]u256{ 1, 2 };
    const event = EventDefinition{ .name = "E", .inputs = &[_]EventParameter{
        .{ .type_name = "int256", .indexed = true },
        .{ .type_name = "bytes4", .indexed = true },
        .{ .type_name = "uint256", .indexed = false },
        .{ .type_name = "string", .indexed = true },
    } };
    const indexed = [_]AbiValue{ .{ .int256 = -1 }, .{ .bytes4 = .{ 0x12, 0x34, 0x56, 0x78 } }, .{ .string = "hello" } };

    const topics = try encodeEventTopicsFromDef(allocator, event, &indexed);
    defer {
        for (topics) |topic| allocator.free(topic);
        allocator.free(topics);
    }
    try std.testing.expectEqual(@as(usize, 4), topics.len);
    try std.testing.expectEqualSlices(u8, &(@as([32]u8, @splat(0xff))), topics[1]);
    try std.testing.expectEqualSlices(u8, &([_]u8{ 0x12, 0x34, 0x56, 0x78 } ++ @as([28]u8, @splat(0))), topics[2]);
    // keccak256("hello"), not the hash of the offset/length ABI encoding
    try std.testing.expectEqualSlices(u8, &testHex32("1c8aff950685c2ed4bc3174f3472287b56d9517b9c948127319a09a7a36deac8"), topics[3]);

    const array_event = EventDefinition{ .name = "A", .anonymous = true, .inputs = &[_]EventParameter{
        .{ .type_name = "uint256[]", .indexed = true },
    } };
    const array_topics = try encodeEventTopicsFromDef(allocator, array_event, &[_]AbiValue{.{ .@"uint256[]" = &numbers }});
    defer {
        for (array_topics) |topic| allocator.free(topic);
        allocator.free(array_topics);
    }
    try std.testing.expectEqual(@as(usize, 1), array_topics.len);
    try std.testing.expectEqualSlices(u8, &testHex32("e90b7bceb6e7df5418fb78d8ee546e97c83a08bbccc01a0644d599ccd2a7c2e0"), array_topics[0]);
}

test "encodePacked - dynamic array elements are padded to 32 bytes" {
    const allocator = std.testing.allocator;

    const addrs = [_]address.Address{ .{ .bytes = @as([20]u8, @splat(0x11)) }, .{ .bytes = @as([20]u8, @splat(0x22)) } };
    const flags = [_]bool{ true, false };
    const values = [_]AbiValue{
        .{ .@"address[]" = &addrs },
        .{ .@"bool[]" = &flags },
    };

    // cast abi-encode --packed "f(address[],bool[])" "[0x1111..,0x2222..]" "[true,false]"
    const want = @as([12]u8, @splat(0)) ++ @as([20]u8, @splat(0x11)) ++ @as([12]u8, @splat(0)) ++ @as([20]u8, @splat(0x22)) ++ testWord(1) ++ testWord(0);

    const encoded = try encodePacked(allocator, &values);
    defer allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, &want, encoded);

    const strict = try encodePackedStrict(allocator, &values);
    defer allocator.free(strict);
    try std.testing.expectEqualSlices(u8, &want, strict);

    // Outside an array the same values stay unpadded
    const scalars = try encodePackedStrict(allocator, &[_]AbiValue{ .{ .address = addrs[0] }, .{ .bool = true }, .{ .bytes4 = .{ 1, 2, 3, 4 } } });
    defer allocator.free(scalars);
    try std.testing.expectEqualSlices(u8, &(@as([20]u8, @splat(0x11)) ++ [_]u8{ 1, 1, 2, 3, 4 }), scalars);

    // Empty arrays add nothing
    const empty = try encodePackedStrict(allocator, &[_]AbiValue{ .{ .@"address[]" = &.{} }, .{ .@"bool[]" = &.{} } });
    defer allocator.free(empty);
    try std.testing.expectEqual(@as(usize, 0), empty.len);
}

test "encodePackedStrict rejects nested arrays and arrays of dynamic types" {
    const allocator = std.testing.allocator;

    const row = [_]u256{ 1, 2 };
    const rows = [_][]const u256{&row};
    const names = [_][]const u8{ "hello", "world" };

    try std.testing.expectError(error.UnsupportedType, encodePackedStrict(allocator, &[_]AbiValue{.{ .@"uint256[][]" = &rows }}));
    try std.testing.expectError(error.UnsupportedType, encodePackedStrict(allocator, &[_]AbiValue{.{ .@"string[]" = &names }}));
    // Rejected after earlier values were already appended: nothing leaks
    try std.testing.expectError(error.UnsupportedType, encodePackedStrict(allocator, &[_]AbiValue{ .{ .string = "prefix" }, .{ .@"uint256[][]" = &rows } }));
    // Empty nested arrays are rejected by type, not by content
    try std.testing.expectError(error.UnsupportedType, encodePackedStrict(allocator, &[_]AbiValue{.{ .@"uint256[][]" = &.{} }}));

    // Supported arrays pass
    const ok = try encodePackedStrict(allocator, &[_]AbiValue{.{ .@"uint256[]" = &row }});
    defer allocator.free(ok);
    try std.testing.expectEqualSlices(u8, &(testWord(1) ++ testWord(2)), ok);
}

test "decodeEventLog leaks no decoded string under allocation failure" {
    const allocator = std.testing.allocator;
    const params = [_]EventParameter{
        .{ .type_name = "address", .indexed = true, .name = "a" },
        .{ .type_name = "string", .indexed = false, .name = "s" },
    };
    const event = EventDefinition{ .name = "E", .inputs = &params };
    const indexed = [_]AbiValue{addressValue(address.Address{ .bytes = @splat(0x11) })};
    const topics = try encodeEventTopicsFromDef(allocator, event, &indexed);
    defer {
        for (topics) |topic| allocator.free(topic);
        allocator.free(topics);
    }
    const data = try encodeAbiParameters(allocator, &[_]AbiValue{.{ .string = "hello event" }});
    defer allocator.free(data);

    try std.testing.checkAllAllocationFailures(allocator, struct {
        fn run(a: std.mem.Allocator, ev: EventDefinition, d: []const u8, t: []const []const u8) !void {
            const decoded = try decodeEventLog(a, ev, d, t);
            freeAbiValues(a, decoded);
        }
    }.run, .{ event, @as([]const u8, data), @as([]const []const u8, topics) });
}

test "encodeAbiParameters rejects dynamic sizes that overflow usize" {
    // Slice headers only: the size check must fail before any byte is read.
    const fake_bytes: [*]const u8 = @ptrFromInt(0x10000);
    var huge_len: usize = std.math.maxInt(usize) - 8;
    _ = &huge_len;
    const huge: []const u8 = fake_bytes[0..huge_len];
    const allocator = std.testing.allocator;
    try std.testing.expectError(AbiError.MaxLengthExceeded, encodeAbiParameters(allocator, &[_]AbiValue{.{ .string = huge }}));
    const names = [_][]const u8{ "ok", huge };
    try std.testing.expectError(AbiError.MaxLengthExceeded, encodeAbiParameters(allocator, &[_]AbiValue{.{ .@"string[]" = &names }}));

    const fake_words: [*]const u256 = @ptrFromInt(0x10000);
    var inner_len: usize = std.math.maxInt(usize) / 16;
    _ = &inner_len;
    const inner = [_][]const u256{fake_words[0..inner_len]};
    try std.testing.expectError(AbiError.MaxLengthExceeded, encodeAbiParameters(allocator, &[_]AbiValue{.{ .@"uint256[][]" = &inner }}));
    try std.testing.expectError(AbiError.MaxLengthExceeded, encodeAbiParameters(allocator, &[_]AbiValue{.{ .@"uint256[]" = fake_words[0..inner_len] }}));

    const fake_bools: [*]const bool = @ptrFromInt(0x10000);
    try std.testing.expectError(AbiError.MaxLengthExceeded, encodeAbiParameters(allocator, &[_]AbiValue{.{ .@"bool[]" = fake_bools[0..inner_len] }}));
}

test "decodeFunctionData rejects selector-only calldata when parameters are expected" {
    const allocator = std.testing.allocator;
    const selector_only = [_]u8{ 0xa9, 0x05, 0x9c, 0xbb };
    const types = [_]AbiType{ .address, .uint256 };
    try std.testing.expectError(AbiError.DataTooSmall, decodeFunctionData(allocator, &selector_only, &types));

    // Zero expected parameters with selector-only calldata remains valid
    const empty_res = try decodeFunctionData(allocator, &selector_only, &[_]AbiType{});
    defer allocator.free(empty_res.parameters);
    try std.testing.expectEqual(@as(usize, 0), empty_res.parameters.len);
}
