//! Canonical word and dynamic-tail layouts shared by the ERC bindings.
//! Addresses use the same 20 bytes as primitives.Address.bytes. Returned
//! slices borrow the input or caller's buffer. Inputs must not alias output.
const std = @import("std");
pub const Address = [20]u8;
pub const Word = [32]u8;
pub const Error = error{ InvalidEncoding, BufferTooSmall, LengthMismatch };

pub fn word(n: u256) Word {
    var w: Word = undefined;
    std.mem.writeInt(u256, &w, n, .big);
    return w;
}

pub fn addressWord(a: Address) Word {
    return @as([12]u8, @splat(0)) ++ a;
}

pub fn asAddress(w: Word) Error!Address {
    if (!std.mem.allEqual(u8, w[0..12], 0)) return error.InvalidEncoding;
    return w[12..].*;
}

pub fn uint(data: []const u8) Error!u256 {
    if (data.len != 32) return error.InvalidEncoding;
    return std.mem.readInt(u256, data[0..32], .big);
}

pub fn boolean(data: []const u8) Error!bool {
    return switch (try uint(data)) {
        0 => false,
        1 => true,
        else => error.InvalidEncoding,
    };
}

pub fn event(topics: []const Word, count: usize, signature: u256) Error!void {
    if (topics.len != count or !std.mem.eql(u8, &topics[0], &word(signature))) return error.InvalidEncoding;
}

pub const approval_for_all = 0x17307eab39ab6107e8899845ad3d59bd9653f200f220920489ca2b5937696c31;
pub const transfer = 0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef;
pub const approval = 0x8c5be1e5ebec7d5bd14f71427d1e84f3dd0314c0f7b2291e5b200ac8c7c3b925;

pub const ApprovalForAll = struct { owner: Address, operator: Address, approved: bool };

pub fn decodeApprovalForAllEvent(topics: []const Word, data: []const u8) Error!ApprovalForAll {
    try event(topics, 3, approval_for_all);
    return .{ .owner = try asAddress(topics[1]), .operator = try asAddress(topics[2]), .approved = try boolean(data) };
}

pub const Arg = union(enum) {
    fixed: Word,
    bytes: []const u8,
    addresses: []const Address,
    numbers: []const u256,

    fn tailWords(self: Arg) usize {
        return switch (self) {
            .fixed => 0,
            .bytes => |s| s.len / 32 + @as(usize, @intFromBool(s.len % 32 != 0)),
            .addresses => |s| s.len,
            .numbers => |s| s.len,
        };
    }

    fn writeTail(self: Arg, tail: []u8) void {
        const body = tail[32..];
        switch (self) {
            .fixed => return,
            .bytes => |s| {
                tail[0..32].* = word(s.len);
                @memcpy(body[0..s.len], s);
                @memset(body[s.len..], 0);
            },
            .addresses => |s| {
                tail[0..32].* = word(s.len);
                for (s, 0..) |a, i| body[32 * i ..][0..32].* = addressWord(a);
            },
            .numbers => |s| {
                tail[0..32].* = word(s.len);
                for (s, 0..) |n, i| body[32 * i ..][0..32].* = word(n);
            },
        }
    }
};

/// Preflight the entire call so a short output never receives a partial write.
pub fn call(out: []u8, selector: u32, args: []const Arg) Error![]const u8 {
    if (out.len < 4 or args.len > (out.len - 4) / 32) return error.BufferTooSmall;
    var end = 4 + 32 * args.len;
    for (args) |arg| {
        if (arg == .fixed) continue;
        if (arg.tailWords() >= (out.len - end) / 32) return error.BufferTooSmall;
        end += (1 + arg.tailWords()) * 32;
    }
    std.mem.writeInt(u32, out[0..4], selector, .big);
    var cursor = 4 + 32 * args.len;
    for (args, 0..) |arg, i| {
        const slot = out[4 + 32 * i ..][0..32];
        switch (arg) {
            .fixed => |w| slot.* = w,
            else => {
                slot.* = word(cursor - 4);
                const next = cursor + (1 + arg.tailWords()) * 32;
                arg.writeTail(out[cursor..next]);
                cursor = next;
            },
        }
    }
    return out[0..end];
}

pub fn number(n: u256) Arg {
    return .{ .fixed = word(n) };
}

pub fn address(a: Address) Arg {
    return .{ .fixed = addressWord(a) };
}

/// View over validated ABI uint256 array elements, without native alignment requirements.
pub const Numbers = struct {
    bytes: []const u8,

    pub fn len(self: Numbers) usize {
        return self.bytes.len / 32;
    }

    pub fn get(self: Numbers, i: usize) ?u256 {
        if (i >= self.len()) return null;
        return std.mem.readInt(u256, self.bytes[32 * i ..][0..32], .big);
    }
};

pub fn readNumbers(tail: []const u8) Error!Numbers {
    if (tail.len < 32) return error.InvalidEncoding;
    const count = try uint(tail[0..32]);
    if (count > (tail.len - 32) / 32) return error.InvalidEncoding;
    return .{ .bytes = tail[32..][0 .. 32 * @as(usize, @intCast(count))] };
}

pub fn string(data: []const u8) Error![]const u8 {
    if (data.len < 64 or data.len % 32 != 0 or try uint(data[0..32]) != 32) return error.InvalidEncoding;
    const size = try uint(data[32..64]);
    const payload = data[64..];
    if (size > payload.len or payload.len - size >= 32) return error.InvalidEncoding;
    const n: usize = @intCast(size);
    if (!std.mem.allEqual(u8, payload[n..], 0) or !std.unicode.utf8ValidateSlice(payload[0..n])) return error.InvalidEncoding;
    return payload[0..n];
}

pub fn voidResult(data: []const u8) Error!void {
    if (data.len != 0) return error.InvalidEncoding;
}
