const std = @import("std");

pub const lagrange_len: usize = 4096 * 48;
pub const g2_len: usize = 65 * 96;
pub const monomial_len: usize = 4096 * 48;
pub const monomial_offset = lagrange_len + g2_len;
pub const binary_len = monomial_offset + monomial_len;

/// Parses trusted-setup text into the three point buffers. Every point line
/// must fill its window exactly: `std.fmt.hexToBytes` accepts shorter input
/// and would leave the rest of the buffer uninitialized for c-kzg.
pub fn parseTrustedSetupText(text: []const u8, g1_lagrange: []u8, g2_monomial: []u8, g1_monomial: []u8) error{InternalError}!void {
    var lines = std.mem.splitScalar(u8, text, '\n');
    if (try parseCount(&lines) != 4096) return error.InternalError;
    if (try parseCount(&lines) != 65) return error.InternalError;
    try parsePoints(&lines, g1_lagrange, 48);
    try parsePoints(&lines, g2_monomial, 96);
    try parsePoints(&lines, g1_monomial, 48);
}

fn parseCount(lines: *std.mem.SplitIterator(u8, .scalar)) error{InternalError}!usize {
    const line = lines.next() orelse return error.InternalError;
    return std.fmt.parseInt(usize, std.mem.trim(u8, line, " \t\r\n"), 10) catch error.InternalError;
}

fn parsePoints(lines: *std.mem.SplitIterator(u8, .scalar), out: []u8, comptime point_len: usize) error{InternalError}!void {
    var i: usize = 0;
    while (i < out.len) : (i += point_len) {
        const line = lines.next() orelse return error.InternalError;
        const trimmed = std.mem.trim(u8, line, " \t\r\n");
        if (trimmed.len != 2 * point_len) return error.InternalError;
        _ = std.fmt.hexToBytes(out[i .. i + point_len], trimmed) catch return error.InternalError;
    }
}

/// Encode the canonical text as Lagrange G1, monomial G2, then monomial G1.
pub fn encodeBinary(text: []const u8, bytes: *[binary_len]u8) error{InternalError}!void {
    try parseTrustedSetupText(
        text,
        bytes[0..lagrange_len],
        bytes[lagrange_len..monomial_offset],
        bytes[monomial_offset..],
    );
}
