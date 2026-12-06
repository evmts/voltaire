//! Shared helpers for the OOM sweep suite and the havoc campaign:
//! structure-aware generators (RLP trees, ABI values, access lists), an
//! independent RLP re-encoder used as an oracle, ABI deep equality, and the
//! counting `FailingAllocator` sweep.

const std = @import("std");
const primitives = @import("primitives");

const Allocator = std.mem.Allocator;
const Rlp = primitives.Rlp;
const AbiEncoding = primitives.AbiEncoding;
const AbiValue = AbiEncoding.AbiValue;
const AbiType = AbiEncoding.AbiType;
const Address = primitives.Address;

// ============================================================================
// OOM sweep
// ============================================================================

/// Runs `test_fn(allocator, extra_args...)` once on an unlimited
/// `FailingAllocator` to learn the allocation count N, then N more times with
/// the allocation at index 0..N-1 failing. Every induced failure must surface
/// as `error.OutOfMemory` with allocated bytes == freed bytes; succeeding
/// despite an induced failure means OOM was swallowed. The backing allocator
/// is `std.testing.allocator` in tests, which also catches double frees and
/// leaks of memory freed through a different path.
///
/// Mirrors `std.testing.checkAllAllocationFailures` (0.17.1) but returns N so
/// the suite can report how many failure points it swept.
pub fn sweep(backing: Allocator, comptime test_fn: anytype, extra_args: anytype) !usize {
    const needed = blk: {
        var fa = std.testing.FailingAllocator.init(backing, .{ .resize_fail_index = 0 });
        try @call(.auto, test_fn, .{fa.allocator()} ++ extra_args);
        if (fa.allocated_bytes != fa.freed_bytes) return error.MemoryLeakDetected;
        break :blk fa.alloc_index;
    };
    for (0..needed) |fail_index| {
        var fa = std.testing.FailingAllocator.init(backing, .{ .fail_index = fail_index, .resize_fail_index = 0 });
        if (@call(.auto, test_fn, .{fa.allocator()} ++ extra_args)) |_| {
            if (fa.has_induced_failure) return error.SwallowedOutOfMemoryError;
            return error.NondeterministicMemoryUsage;
        } else |err| switch (err) {
            error.OutOfMemory => if (fa.allocated_bytes != fa.freed_bytes) {
                std.debug.print("\n[oom] leak at fail_index {d}/{d}: allocated={d} freed={d}\n", .{
                    fail_index, needed, fa.allocated_bytes, fa.freed_bytes,
                });
                return error.MemoryLeakDetected;
            },
            else => |e| return e,
        }
    }
    return needed;
}

// ============================================================================
// RLP
// ============================================================================

/// Independent RLP list header + payload writer (the oracle never calls the
/// production list encoder).
pub fn rlpWrap(allocator: Allocator, payload: []const u8, base: u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    if (payload.len <= 55) {
        try out.append(allocator, base + @as(u8, @intCast(payload.len)));
    } else {
        var len_buf: [8]u8 = undefined;
        var n = payload.len;
        var len_len: usize = 0;
        while (n > 0) : (n >>= 8) {
            len_buf[7 - len_len] = @truncate(n);
            len_len += 1;
        }
        try out.append(allocator, base + 55 + @as(u8, @intCast(len_len)));
        try out.appendSlice(allocator, len_buf[8 - len_len ..]);
    }
    try out.appendSlice(allocator, payload);
    return out.toOwnedSlice(allocator);
}

/// Oracle encoder for a decoded `Rlp.Data` tree.
pub fn rlpEncodeData(allocator: Allocator, data: Rlp.Data) ![]u8 {
    switch (data) {
        .String => |s| {
            if (s.len == 1 and s[0] < 0x80) return allocator.dupe(u8, s);
            return rlpWrap(allocator, s, 0x80);
        },
        .List => |items| {
            var payload: std.ArrayList(u8) = .empty;
            defer payload.deinit(allocator);
            for (items) |item| {
                const enc = try rlpEncodeData(allocator, item);
                defer allocator.free(enc);
                try payload.appendSlice(allocator, enc);
            }
            return rlpWrap(allocator, payload.items, 0xc0);
        },
    }
}

/// Count `.String` leaves and the maximum list nesting of a tree.
pub fn rlpShape(data: Rlp.Data, depth: u32, strings: *usize, max_depth: *u32) void {
    max_depth.* = @max(max_depth.*, depth);
    switch (data) {
        .String => strings.* += 1,
        .List => |items| for (items) |item| rlpShape(item, depth + 1, strings, max_depth),
    }
}

/// Generate a canonical RLP encoding of a random tree (strings at the
/// 0/1/55/56/long boundaries, nested lists up to `max_depth`).
pub fn genRlp(allocator: Allocator, rng: std.Random, depth: u32, max_depth: u32) ![]u8 {
    if (depth < max_depth and rng.uintLessThan(u8, 3) == 0) {
        var payload: std.ArrayList(u8) = .empty;
        defer payload.deinit(allocator);
        const n = rng.uintLessThan(usize, 5);
        for (0..n) |_| {
            const item = try genRlp(allocator, rng, depth + 1, max_depth);
            defer allocator.free(item);
            try payload.appendSlice(allocator, item);
        }
        return rlpWrap(allocator, payload.items, 0xc0);
    }
    const lens = [_]usize{ 0, 1, 1, 2, 20, 32, 55, 56, 57, 100, 300 };
    const len = lens[rng.uintLessThan(usize, lens.len)];
    const bytes = try allocator.alloc(u8, len);
    defer allocator.free(bytes);
    rng.bytes(bytes);
    if (len == 1 and rng.boolean()) bytes[0] &= 0x7f;
    return Rlp.encodeBytes(allocator, bytes);
}

/// RLP nested `depth` times: `[[[...[0x01]...]]]`.
pub fn nestedRlp(buf: []u8, depth: usize) []const u8 {
    std.debug.assert(buf.len > depth);
    // Innermost is the single byte 0x01; each wrapper adds one 0xc0+len byte.
    for (0..depth) |i| buf[i] = 0xc0 + @as(u8, @intCast(depth - i));
    buf[depth] = 0x01;
    return buf[0 .. depth + 1];
}

// ============================================================================
// ABI
// ============================================================================

pub const abi_types = std.enums.values(AbiType);

pub fn randomAddress(rng: std.Random) Address {
    var a: Address = undefined;
    rng.bytes(&a.bytes);
    return a;
}

fn randomU256(rng: std.Random) u256 {
    return switch (rng.uintLessThan(u8, 5)) {
        0 => 0,
        1 => std.math.maxInt(u256),
        2 => rng.int(u64),
        else => rng.int(u256),
    };
}

fn randomUtf8(arena: Allocator, rng: std.Random) ![]u8 {
    const len = rng.uintLessThan(usize, 70);
    const s = try arena.alloc(u8, len);
    for (s) |*c| c.* = 0x20 + rng.uintLessThan(u8, 0x5f);
    return s;
}

fn randomBytes(arena: Allocator, rng: std.Random) ![]u8 {
    const lens = [_]usize{ 0, 1, 31, 32, 33, 64, 65, 100 };
    const s = try arena.alloc(u8, lens[rng.uintLessThan(usize, lens.len)]);
    rng.bytes(s);
    return s;
}

/// Generate a value of `t`. Slices live in `arena`.
pub fn genAbiValue(arena: Allocator, rng: std.Random, t: AbiType) !AbiValue {
    const n = rng.uintLessThan(usize, 5);
    return switch (t) {
        inline .uint8, .uint16, .uint32, .uint64, .uint128, .int8, .int16, .int32, .int64, .int128, .int256 => |tag| @unionInit(AbiValue, @tagName(tag), rng.int(@FieldType(AbiValue, @tagName(tag)))),
        .uint256 => .{ .uint256 = randomU256(rng) },
        .address => .{ .address = randomAddress(rng) },
        .bool => .{ .bool = rng.boolean() },
        inline .bytes1, .bytes2, .bytes3, .bytes4, .bytes8, .bytes16, .bytes32 => |tag| blk: {
            var v: @FieldType(AbiValue, @tagName(tag)) = undefined;
            rng.bytes(&v);
            break :blk @unionInit(AbiValue, @tagName(tag), v);
        },
        .bytes => .{ .bytes = try randomBytes(arena, rng) },
        .string => .{ .string = try randomUtf8(arena, rng) },
        .@"uint256[]" => blk: {
            const v = try arena.alloc(u256, n);
            for (v) |*x| x.* = randomU256(rng);
            break :blk .{ .@"uint256[]" = v };
        },
        .@"bytes32[]" => blk: {
            const v = try arena.alloc([32]u8, n);
            for (v) |*x| rng.bytes(x);
            break :blk .{ .@"bytes32[]" = v };
        },
        .@"address[]" => blk: {
            const v = try arena.alloc(Address, n);
            for (v) |*x| x.* = randomAddress(rng);
            break :blk .{ .@"address[]" = v };
        },
        .@"string[]" => blk: {
            const v = try arena.alloc([]const u8, n);
            for (v) |*x| x.* = try randomUtf8(arena, rng);
            break :blk .{ .@"string[]" = v };
        },
        .@"bool[]" => blk: {
            const v = try arena.alloc(bool, n);
            for (v) |*x| x.* = rng.boolean();
            break :blk .{ .@"bool[]" = v };
        },
        .@"uint256[][]" => blk: {
            const v = try arena.alloc([]const u256, n);
            for (v) |*x| {
                const inner = try arena.alloc(u256, rng.uintLessThan(usize, 4));
                for (inner) |*y| y.* = randomU256(rng);
                x.* = inner;
            }
            break :blk .{ .@"uint256[][]" = v };
        },
        .@"uint256[2]" => .{ .@"uint256[2]" = .{ randomU256(rng), randomU256(rng) } },
        .@"uint256[3]" => .{ .@"uint256[3]" = .{ randomU256(rng), randomU256(rng), randomU256(rng) } },
        .@"address[2]" => .{ .@"address[2]" = .{ randomAddress(rng), randomAddress(rng) } },
        .@"bool[4]" => .{ .@"bool[4]" = .{ rng.boolean(), rng.boolean(), rng.boolean(), rng.boolean() } },
        .@"bytes4[2]" => blk: {
            var v: [2][4]u8 = undefined;
            rng.bytes(&v[0]);
            rng.bytes(&v[1]);
            break :blk .{ .@"bytes4[2]" = v };
        },
    };
}

fn sliceEql(comptime T: type, a: []const T, b: []const T) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (!std.meta.eql(x, y)) return false;
    return true;
}

/// Deep equality of two ABI values (slices compared by content).
pub fn abiEql(a: AbiValue, b: AbiValue) bool {
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    return switch (a) {
        .bytes, .string => |x| std.mem.eql(u8, x, if (b == .bytes) b.bytes else b.string),
        .@"uint256[]" => |x| sliceEql(u256, x, b.@"uint256[]"),
        .@"bytes32[]" => |x| sliceEql([32]u8, x, b.@"bytes32[]"),
        .@"address[]" => |x| sliceEql(Address, x, b.@"address[]"),
        .@"bool[]" => |x| sliceEql(bool, x, b.@"bool[]"),
        .@"string[]" => |x| blk: {
            const y = b.@"string[]";
            if (x.len != y.len) break :blk false;
            for (x, y) |p, q| if (!std.mem.eql(u8, p, q)) break :blk false;
            break :blk true;
        },
        .@"uint256[][]" => |x| blk: {
            const y = b.@"uint256[][]";
            if (x.len != y.len) break :blk false;
            for (x, y) |p, q| if (!sliceEql(u256, p, q)) break :blk false;
            break :blk true;
        },
        inline else => |x, tag| std.meta.eql(x, @field(b, @tagName(tag))),
    };
}

/// Byte width of one value's static head (32, or 32*k for fixed arrays).
pub fn headSize(t: AbiType) usize {
    return if (t.is_fixed_array()) t.size().? else 32;
}

/// Natural packed width of an elementary value, or null for arrays/dynamic.
pub fn packedWidth(t: AbiType) ?usize {
    if (t.is_dynamic() or t.is_fixed_array()) return null;
    return switch (t) {
        .bool => 1,
        else => t.size().?,
    };
}

// ============================================================================
// Hex
// ============================================================================

pub fn hexDigit(rng: std.Random) u8 {
    const digits = "0123456789abcdefABCDEF";
    return digits[rng.uintLessThan(usize, digits.len)];
}
