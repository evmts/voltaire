//! Zig oracle for the Voltaire three-way differential campaign (Workstream L).
//!
//! Speaks the line protocol in `/tmp/qf03-audit/L-protocol.md`: one request per
//! stdin line, one response line per request, flushed after every line.
//! Every op calls a PRODUCTION Zig API from `primitives` / `crypto`; this file
//! only parses requests and formats responses.

const std = @import("std");
const primitives = @import("primitives");
const crypto = @import("crypto");

const Hex = primitives.Hex;
const Rlp = primitives.Rlp;
const Abi = primitives.AbiEncoding;
const Address = primitives.Address;
const Signature = primitives.Signature;
const U256 = primitives.Uint(256, 4);
const secp = crypto.secp256k1;

const max_line = 1 << 24;
const max_tokens = 4;
const max_item_depth = 64;
const max_rlp_shape = 7;

const Request = error{BadRequest};

/// Parsed RLP_ENC ITEM tree.
const Node = union(enum) {
    bytes: []const u8,
    list: []const Node,
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const in_buf = try gpa.alloc(u8, max_line);
    defer gpa.free(in_buf);
    var out_buf: [1 << 16]u8 = undefined;
    var stdin = std.Io.File.stdin().readerStreaming(init.io, in_buf);
    var stdout = std.Io.File.stdout().writer(init.io, &out_buf);
    const out = &stdout.interface;

    while (try stdin.interface.takeDelimiter('\n')) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        const alloc = arena.allocator();

        var resp: std.Io.Writer.Allocating = .init(alloc);
        handle(alloc, line, &resp.writer) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => {
                resp.clearRetainingCapacity();
                try resp.writer.writeAll("ERR bad-request");
            },
        };
        try out.writeAll(resp.written());
        try out.writeByte('\n');
        try out.flush();
    }
}

fn handle(alloc: std.mem.Allocator, line: []const u8, w: *std.Io.Writer) !void {
    var tokens: [max_tokens]([]const u8) = undefined;
    var count: usize = 0;
    var it = std.mem.splitScalar(u8, line, ' ');
    while (it.next()) |tok| {
        if (count == max_tokens or tok.len == 0) return error.BadRequest;
        tokens[count] = tok;
        count += 1;
    }
    if (count == 0) return error.BadRequest;
    const op = tokens[0];
    const args = tokens[1..count];

    if (eql(op, "PING")) {
        try arity(args, 0);
        return w.writeAll("PONG");
    }
    if (eql(op, "KECCAK")) {
        try arity(args, 1);
        const hash = crypto.HashUtils.keccak256(try parseBytes(alloc, args[0]));
        return writeBytes(w, &hash);
    }
    if (eql(op, "HEX_ENC")) {
        try arity(args, 1);
        return w.writeAll(try Hex.bytesToHex(alloc, try parseBytes(alloc, args[0])));
    }
    if (eql(op, "HEX_DEC")) {
        try arity(args, 1);
        const bytes = Hex.hexToBytes(alloc, args[0]) catch return w.writeAll("ERR");
        try w.writeAll("OK ");
        return writeBytes(w, bytes);
    }
    if (eql(op, "ADDR_ABI") or eql(op, "ADDR_FROMABI")) return handleAddress(alloc, op, args, w);
    if (eql(op, "RLP_ENC")) return handleRlpEnc(alloc, args, w);
    if (eql(op, "RLP_DEC")) return handleRlpDec(alloc, args, w);
    if (eql(op, "ABI_ENC")) return handleAbiEnc(alloc, args, w);
    if (eql(op, "U256_WRAP")) return handleWrap(args, w);
    if (eql(op, "SIG_CHECK")) return handleSigCheck(args, w);
    if (eql(op, "SIG_NORM")) return handleSigNorm(args, w);
    return handleModular(op, args, w);
}

fn handleAddress(alloc: std.mem.Allocator, op: []const u8, args: []const []const u8, w: *std.Io.Writer) !void {
    try arity(args, 1);
    const bytes = try parseBytes(alloc, args[0]);
    if (eql(op, "ADDR_ABI")) {
        const addr = Address.fromBytes(bytes) catch return error.BadRequest;
        const word = Address.toAbiEncoded(addr);
        return writeBytes(w, &word);
    }
    if (bytes.len != 32) return error.BadRequest;
    const addr = Address.fromAbiEncoded(bytes) catch return w.writeAll("ERR");
    try w.writeAll("OK ");
    return writeBytes(w, &addr.bytes);
}

fn handleModular(op: []const u8, args: []const []const u8, w: *std.Io.Writer) !void {
    try arity(args, 3);
    const a = try parseNum(args[0]);
    const b = try parseNum(args[1]);
    const m = try parseNum(args[2]);
    const result = if (eql(op, "ADDMOD"))
        secp.addmod(a, b, m)
    else if (eql(op, "MULMOD"))
        secp.mulmod(a, b, m)
    else if (eql(op, "SUBMOD")) blk: {
        if (m == 0) return error.BadRequest;
        break :blk secp.submod(a, b, m);
    } else if (eql(op, "POWMOD")) blk: {
        if (m == 0) return error.BadRequest;
        break :blk secp.powmod(a, b, m);
    } else return error.BadRequest;
    return writeNum(w, result);
}

fn handleWrap(args: []const []const u8, w: *std.Io.Writer) !void {
    try arity(args, 2);
    const a = U256.from_native(try parseNum(args[0]));
    const b = U256.from_native(try parseNum(args[1]));
    try writeNum(w, a.wrapping_add(b).to_native());
    try w.writeByte(' ');
    try writeNum(w, a.wrapping_sub(b).to_native());
    try w.writeByte(' ');
    try writeNum(w, a.wrapping_mul(b).to_native());
}

fn handleSigCheck(args: []const []const u8, w: *std.Io.Writer) !void {
    try arity(args, 2);
    const r = try parseNum(args[0]);
    const s = try parseNum(args[1]);
    const valid = secp.unauditedValidateSignature(r, s);
    // SIG_CHECK reports the upper bound independently of validity. Zig's
    // canonicality check additionally rejects zero. Check both contracts.
    const low_s = s <= (secp.SECP256K1_N >> 1);
    const canonical = Signature.fromSecp256k1(be(r), be(s), null).isCanonical();
    if (canonical != (s != 0 and low_s)) return error.CanonicalMismatch;
    try w.writeAll(if (valid) "1 " else "0 ");
    try w.writeAll(if (low_s) "1" else "0");
}

fn handleSigNorm(args: []const []const u8, w: *std.Io.Writer) !void {
    try arity(args, 2);
    const s = try parseNum(args[0]);
    const v = std.math.cast(u8, try parseNum(args[1])) orelse return error.BadRequest;
    const normalized = Signature.fromSecp256k1(be(1), be(s), v).normalize();
    try writeNum(w, std.mem.readInt(u256, &normalized.s, .big));
    try w.writeByte(' ');
    const v_out = normalized.v orelse return error.BadRequest;
    try writeNum(w, v_out);
}

fn handleRlpDec(alloc: std.mem.Allocator, args: []const []const u8, w: *std.Io.Writer) !void {
    try arity(args, 1);
    const input = try parseBytes(alloc, args[0]);
    const decoded = Rlp.decode(alloc, input, false) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return w.writeAll("ERR"),
    };
    defer decoded.data.deinit(alloc);
    try w.writeAll("OK ");
    try writeItem(w, decoded.data);
}

fn writeItem(w: *std.Io.Writer, data: Rlp.Data) !void {
    switch (data) {
        .String => |bytes| try writeBytes(w, bytes),
        .List => |items| {
            try w.writeByte('[');
            for (items, 0..) |item, i| {
                if (i != 0) try w.writeByte(',');
                try writeItem(w, item);
            }
            try w.writeByte(']');
        },
    }
}

fn handleRlpEnc(alloc: std.mem.Allocator, args: []const []const u8, w: *std.Io.Writer) !void {
    try arity(args, 1);
    var pos: usize = 0;
    const root = try parseItem(alloc, args[0], &pos, 0);
    if (pos != args[0].len) return error.BadRequest;

    // Production `Rlp.encode` is comptime-typed: it encodes nested slices whose
    // byte leaves all sit at one depth D (type `[]const ...[]const u8`, D
    // levels). Empty lists are fine above D. Any other shape has no
    // production encoder, so the protocol answer is `NA`.
    const depth = leafDepth(root, 0) orelse listDepth(root, 0) + 1;
    inline for (0..max_rlp_shape + 1) |d| {
        if (depth == d) {
            const typed = buildShape(d, alloc, root) catch |err| switch (err) {
                error.OutOfMemory => return err,
                error.Shape => return w.writeAll("NA"),
            };
            const encoded = if (d == 0) try Rlp.encodeBytes(alloc, typed) else try Rlp.encode(alloc, typed);
            return writeBytes(w, encoded);
        }
    }
    return w.writeAll("NA");
}

fn Shape(comptime d: usize) type {
    return if (d == 0) []const u8 else []const Shape(d - 1);
}

fn buildShape(comptime d: usize, alloc: std.mem.Allocator, node: Node) error{ OutOfMemory, Shape }!Shape(d) {
    if (comptime d == 0) {
        return switch (node) {
            .bytes => |b| b,
            .list => error.Shape,
        };
    } else {
        const items = switch (node) {
            .list => |l| l,
            .bytes => return error.Shape,
        };
        const out = try alloc.alloc(Shape(d - 1), items.len);
        for (items, out) |item, *slot| slot.* = try buildShape(d - 1, alloc, item);
        return out;
    }
}

/// Depth of the first byte-string leaf (root = 0), or null if there is none.
fn leafDepth(node: Node, depth: usize) ?usize {
    switch (node) {
        .bytes => return depth,
        .list => |items| {
            for (items) |item| {
                if (leafDepth(item, depth + 1)) |d| return d;
            }
            return null;
        },
    }
}

/// Depth of the deepest list node (root = 0). Only called on byte-free trees.
fn listDepth(node: Node, depth: usize) usize {
    var deepest = depth;
    switch (node) {
        .bytes => {},
        .list => |items| {
            for (items) |item| deepest = @max(deepest, listDepth(item, depth + 1));
        },
    }
    return deepest;
}

fn parseItem(alloc: std.mem.Allocator, s: []const u8, pos: *usize, depth: usize) !Node {
    if (depth > max_item_depth or pos.* >= s.len) return error.BadRequest;
    if (s[pos.*] != '[') {
        const start = pos.*;
        while (pos.* < s.len and s[pos.*] != ',' and s[pos.*] != ']') pos.* += 1;
        const tok = s[start..pos.*];
        if (tok.len == 0) return error.BadRequest;
        return .{ .bytes = try parseBytes(alloc, tok) };
    }
    pos.* += 1;
    var items = std.ArrayList(Node).empty;
    if (pos.* < s.len and s[pos.*] == ']') {
        pos.* += 1;
        return .{ .list = &.{} };
    }
    while (true) {
        try items.append(alloc, try parseItem(alloc, s, pos, depth + 1));
        if (pos.* >= s.len) return error.BadRequest;
        const c = s[pos.*];
        pos.* += 1;
        if (c == ']') break;
        if (c != ',') return error.BadRequest;
    }
    return .{ .list = try items.toOwnedSlice(alloc) };
}

fn handleAbiEnc(alloc: std.mem.Allocator, args: []const []const u8, w: *std.Io.Writer) !void {
    try arity(args, 2);
    var values = std.ArrayList(Abi.AbiValue).empty;
    var types = std.mem.splitScalar(u8, args[0], ',');
    var vals = std.mem.splitScalar(u8, args[1], ',');
    while (types.next()) |ty| {
        const val = vals.next() orelse return error.BadRequest;
        try values.append(alloc, try abiValue(alloc, ty, val));
    }
    if (vals.next() != null) return error.BadRequest;
    const encoded = try Abi.encodeAbiParameters(alloc, values.items);
    return writeBytes(w, encoded);
}

fn abiValue(alloc: std.mem.Allocator, ty: []const u8, val: []const u8) !Abi.AbiValue {
    if (eql(ty, "uint256")) return Abi.uint256_value(try parseNum(val));
    if (eql(ty, "bool")) {
        if (eql(val, "0")) return Abi.boolValue(false);
        if (eql(val, "1")) return Abi.boolValue(true);
        return error.BadRequest;
    }
    if (eql(ty, "address")) {
        if (val.len != 40) return error.BadRequest;
        const addr = Address.fromBytes(try parseBytes(alloc, val)) catch return error.BadRequest;
        return Abi.addressValue(addr);
    }
    if (eql(ty, "bytes")) return Abi.bytesValue(try parseBytes(alloc, val));
    if (eql(ty, "string")) return Abi.stringValue(try parseBytes(alloc, val));
    return error.BadRequest;
}

fn arity(args: []const []const u8, n: usize) Request!void {
    if (args.len != n) return error.BadRequest;
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn isHexDigit(c: u8) bool {
    return (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f');
}

/// BYTES token: `-` (empty) or an even number of lowercase hex digits.
fn parseBytes(alloc: std.mem.Allocator, tok: []const u8) ![]u8 {
    if (eql(tok, "-")) return alloc.alloc(u8, 0);
    if (tok.len == 0 or tok.len % 2 != 0) return error.BadRequest;
    for (tok) |c| if (!isHexDigit(c)) return error.BadRequest;
    const out = try alloc.alloc(u8, tok.len / 2);
    _ = std.fmt.hexToBytes(out, tok) catch return error.BadRequest;
    return out;
}

/// NUM token: 1..64 lowercase hex digits.
fn parseNum(tok: []const u8) Request!u256 {
    if (tok.len == 0 or tok.len > 64) return error.BadRequest;
    for (tok) |c| if (!isHexDigit(c)) return error.BadRequest;
    return std.fmt.parseUnsigned(u256, tok, 16) catch error.BadRequest;
}

fn be(v: u256) [32]u8 {
    var out: [32]u8 = undefined;
    std.mem.writeInt(u256, &out, v, .big);
    return out;
}

fn writeNum(w: *std.Io.Writer, v: u256) !void {
    try w.print("{x}", .{v});
}

fn writeBytes(w: *std.Io.Writer, bytes: []const u8) !void {
    if (bytes.len == 0) return w.writeAll("-");
    const digits = "0123456789abcdef";
    for (bytes) |b| {
        try w.writeByte(digits[b >> 4]);
        try w.writeByte(digits[b & 0x0f]);
    }
}
