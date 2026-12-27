const std = @import("std");
const basicTypes = @import("basicTypes.zig");

/// SSZ container (struct) encoding
/// See: https://github.com/ethereum/consensus-specs/blob/dev/ssz/simple-serialize.md
///
/// Containers serialize to:
/// 1. Fixed part: All fixed-size fields in declaration order + offsets for variable fields
/// 2. Variable part: Concatenated variable-size fields in declaration order
/// Checks if a type is fixed-size for SSZ purposes
pub fn isFixedSize(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .int, .bool => true,
        .array => |arr| isFixedSize(arr.child),
        .@"struct" => |s| {
            inline for (s.field_types) |FieldType| {
                if (!isFixedSize(FieldType)) return false;
            }
            return true;
        },
        else => false,
    };
}

/// Returns the fixed size of a type in bytes (errors if not fixed-size)
pub fn fixedSize(comptime T: type) !usize {
    if (!isFixedSize(T)) return error.NotFixedSize;

    return switch (@typeInfo(T)) {
        .int => |int| int.bits / 8,
        .bool => 1,
        .array => |arr| {
            const child_size = try fixedSize(arr.child);
            return arr.len * child_size;
        },
        .@"struct" => |s| {
            var total: usize = 0;
            inline for (s.field_types) |FieldType| total += try fixedSize(FieldType);
            return total;
        },
        else => error.UnsupportedType,
    };
}

/// Encodes a container (struct)
/// Caller owns returned memory
pub fn encodeContainer(allocator: std.mem.Allocator, comptime T: type, value: T) ![]u8 {
    const type_info = @typeInfo(T);
    if (type_info != .@"struct") return error.NotAContainer;

    // Calculate sizes
    var fixed_part_size: usize = 0;
    var variable_fields_count: usize = 0;

    const struct_info = type_info.@"struct";
    inline for (struct_info.field_types) |FieldType| {
        if (isFixedSize(FieldType)) {
            fixed_part_size += try fixedSize(FieldType);
        } else {
            fixed_part_size += 4; // offset
            variable_fields_count += 1;
        }
    }

    // For simplicity in this basic implementation, we'll just pack fixed fields
    // A complete implementation would handle variable fields with offsets
    if (variable_fields_count > 0) {
        return error.VariableFieldsNotYetSupported;
    }

    // Allocate result
    const result = try allocator.alloc(u8, fixed_part_size);
    errdefer allocator.free(result);
    try encodeFixedInto(T, value, result);
    return result;
}

pub const EncodeFixedError = error{ NotFixedSize, UnsupportedType, UnsupportedIntSize, UnsupportedFieldType };

/// Serialize a fixed-size SSZ value into `out` (exactly `fixedSize(T)` bytes):
/// unsigned ints little-endian, bools as one byte, arrays and nested
/// containers element by element with no padding.
pub fn encodeFixedInto(comptime T: type, value: T, out: []u8) EncodeFixedError!void {
    switch (@typeInfo(T)) {
        .int => |int| {
            if (int.signedness != .unsigned) return error.UnsupportedIntSize;
            switch (int.bits) {
                8, 16, 32, 64, 128, 256 => std.mem.writeInt(T, out[0 .. int.bits / 8], value, .little),
                else => return error.UnsupportedIntSize,
            }
        },
        .bool => out[0] = @intFromBool(value),
        .array => |arr| {
            const step = try fixedSize(arr.child);
            for (value, 0..) |item, i| try encodeFixedInto(arr.child, item, out[i * step ..][0..step]);
        },
        .@"struct" => |info| {
            var offset: usize = 0;
            inline for (info.field_names, info.field_types) |name, FieldType| {
                const size = try fixedSize(FieldType);
                try encodeFixedInto(FieldType, @field(value, name), out[offset..][0..size]);
                offset += size;
            }
        },
        else => return error.UnsupportedFieldType,
    }
}

test "isFixedSize" {
    try std.testing.expect(isFixedSize(u8));
    try std.testing.expect(isFixedSize(u16));
    try std.testing.expect(isFixedSize(u32));
    try std.testing.expect(isFixedSize(u64));
    try std.testing.expect(isFixedSize(bool));
    try std.testing.expect(isFixedSize([32]u8));
    try std.testing.expect(!isFixedSize([]u8));
    try std.testing.expect(!isFixedSize([]const u8));
}

test "fixedSize" {
    try std.testing.expectEqual(@as(usize, 1), try fixedSize(u8));
    try std.testing.expectEqual(@as(usize, 2), try fixedSize(u16));
    try std.testing.expectEqual(@as(usize, 4), try fixedSize(u32));
    try std.testing.expectEqual(@as(usize, 8), try fixedSize(u64));
    try std.testing.expectEqual(@as(usize, 1), try fixedSize(bool));
    try std.testing.expectEqual(@as(usize, 32), try fixedSize([32]u8));
}

test "fixedSize struct is sum of field sizes, no padding" {
    const S = struct { a: u8, b: u64 };
    try std.testing.expectEqual(@as(usize, 9), try fixedSize(S));
}

test "encodeContainer simple struct" {
    const TestStruct = struct {
        a: u8,
        b: u16,
        c: u32,
    };

    const allocator = std.testing.allocator;
    const value = TestStruct{
        .a = 0x01,
        .b = 0x0203,
        .c = 0x04050607,
    };

    const result = try encodeContainer(allocator, TestStruct, value);
    defer allocator.free(result);

    try std.testing.expectEqual(@as(usize, 7), result.len); // 1 + 2 + 4
    try std.testing.expectEqual(@as(u8, 0x01), result[0]);
    try std.testing.expectEqual(@as(u8, 0x03), result[1]); // little-endian
    try std.testing.expectEqual(@as(u8, 0x02), result[2]);
    try std.testing.expectEqual(@as(u8, 0x07), result[3]); // little-endian
    try std.testing.expectEqual(@as(u8, 0x06), result[4]);
    try std.testing.expectEqual(@as(u8, 0x05), result[5]);
    try std.testing.expectEqual(@as(u8, 0x04), result[6]);
}

test "encodeContainer with bool" {
    const TestStruct = struct {
        flag: bool,
        value: u8,
    };

    const allocator = std.testing.allocator;
    const value = TestStruct{
        .flag = true,
        .value = 42,
    };

    const result = try encodeContainer(allocator, TestStruct, value);
    defer allocator.free(result);

    try std.testing.expectEqual(@as(usize, 2), result.len);
    try std.testing.expectEqual(@as(u8, 1), result[0]);
    try std.testing.expectEqual(@as(u8, 42), result[1]);
}

test "encodeContainer serializes array elements packed and little-endian" {
    const allocator = std.testing.allocator;
    const Inner = struct { a: u8, b: u64 };
    const S = struct { words: [2]u16, inner: [2]Inner, flags: [3]bool };
    const result = try encodeContainer(allocator, S, .{
        .words = .{ 0x0102, 0x0304 },
        .inner = .{ .{ .a = 0xaa, .b = 0x0807060504030201 }, .{ .a = 0xbb, .b = 1 } },
        .flags = .{ true, false, true },
    });
    defer allocator.free(result);
    const expected = [_]u8{ 0x02, 0x01, 0x04, 0x03 } ++
        [_]u8{ 0xaa, 1, 2, 3, 4, 5, 6, 7, 8 } ++
        [_]u8{ 0xbb, 1, 0, 0, 0, 0, 0, 0, 0 } ++
        [_]u8{ 1, 0, 1 };
    try std.testing.expectEqualSlices(u8, &expected, result);
}

test "encodeContainer rejects array elements with non-SSZ integer widths" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(error.UnsupportedIntSize, encodeContainer(allocator, struct { a: [2]u24 }, .{ .a = .{ 1, 2 } }));
    try std.testing.expectError(error.UnsupportedIntSize, encodeContainer(allocator, struct { a: [4]u1 }, .{ .a = .{ 1, 0, 1, 0 } }));
}
