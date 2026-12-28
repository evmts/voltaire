//! In-memory node for tests. Every block has two transactions.

const std = @import("std");
const primitives = @import("primitives");
const provider_mod = @import("provider");
const Provider = provider_mod.Provider;
const Response = provider_mod.Response;
const Allocator = std.mem.Allocator;

const TestChain = @This();

head: u64,
/// Fork of the canonical block at each height. Change one to replace the block.
forks: [64]u8 = @splat(0),
failure: Failure = .{ .count = 0, .code = 0, .message = "" },
block_receipts: enum { supported, unsupported, missing, truncated } = .supported,
/// Index of a transaction whose receipt is null.
missing_receipt: ?u8 = null,
/// Fork that receipts belong to, if not the canonical one.
receipts_fork: ?u8 = null,
/// Reports `head` for the next `count` requests, like a node that is behind.
lag: struct { count: usize, head: u64 } = .{ .count = 0, .head = 0 },
/// Return this block instead of the requested one.
answer_with_number: ?u64 = null,
/// Report this number for blocks requested by hash.
parent_number: ?u64 = null,
requests: [methods.len]usize = @splat(0),
mutex: std.Io.Mutex = .init,

/// Fails the next `count` block requests.
pub const Failure = struct { count: usize, code: i64, message: []const u8 };

const methods = [_][]const u8{
    "eth_blockNumber",
    "eth_getBlockByNumber",
    "eth_getBlockByHash",
    "eth_getBlockReceipts",
    "eth_getTransactionReceipt",
};

pub fn provider(self: *TestChain) Provider {
    return .{ .ptr = self, .vtable = &.{ .request = respond } };
}

pub fn hashOf(number: u64, fork: u8) primitives.Hash.Hash {
    var hash: primitives.Hash.Hash = @splat(0xcc);
    hash[30] = fork;
    hash[31] = @intCast(number);
    return hash;
}

pub fn transactionHash(number: u64, index: u8) [66]u8 {
    var hash: primitives.Hash.Hash = @splat(0xdd);
    hash[30] = @intCast(number);
    hash[31] = index;
    return "0x".* ++ std.fmt.bytesToHex(hash, .lower);
}

pub fn countOf(self: *const TestChain, method: []const u8) usize {
    return self.requests[indexOf(method)];
}

fn indexOf(method: []const u8) usize {
    for (methods, 0..) |known, index| if (std.mem.eql(u8, known, method)) return index;
    unreachable;
}

fn respond(ptr: *anyopaque, gpa: Allocator, method: []const u8, params: []const u8) Provider.RequestError!Response {
    const self: *TestChain = @ptrCast(@alignCast(ptr));
    var scratch: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer scratch.deinit();
    const arena = scratch.allocator();
    const parsed = std.json.parseFromSliceLeaky(std.json.Value, arena, params, .{}) catch unreachable;
    const args = parsed.array.items;

    self.mutex.lockUncancelable(std.testing.io);
    defer self.mutex.unlock(std.testing.io);
    self.requests[indexOf(method)] += 1;
    const result = switch (indexOf(method)) {
        0 => blk: {
            const head = if (self.lag.count > 0) self.lag.head else self.head;
            self.lag.count -|= 1;
            break :blk try std.fmt.allocPrint(arena, "\"0x{x}\"", .{head});
        },
        1, 2 => blk: {
            if (self.failure.count > 0) {
                self.failure.count -= 1;
                return .initError(gpa, self.failure.code, "{s}", .{self.failure.message});
            }
            break :blk try self.blockJson(arena, args[0].string, args[1].bool);
        },
        3 => blk: {
            const number = std.fmt.parseInt(u64, args[0].string[64..], 16) catch unreachable;
            const first = try self.receiptJson(arena, number, 0);
            break :blk switch (self.block_receipts) {
                .unsupported => return .initError(gpa, -32601, "method not found", .{}),
                .missing => "null",
                .truncated => try std.fmt.allocPrint(arena, "[{s}]", .{first}),
                .supported => try std.fmt.allocPrint(arena, "[{s},{s}]", .{ first, try self.receiptJson(arena, number, 1) }),
            };
        },
        else => blk: {
            const index = std.fmt.parseInt(u8, args[0].string[64..], 16) catch unreachable;
            const number = std.fmt.parseInt(u64, args[0].string[62..64], 16) catch unreachable;
            break :blk if (self.missing_receipt == index) "null" else try self.receiptJson(arena, number, index);
        },
    };
    return .parse(gpa, try std.fmt.allocPrint(arena, "{{\"result\":{s}}}", .{result}), 1);
}

fn receiptJson(self: *const TestChain, arena: Allocator, number: u64, index: u8) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, "{{\"transactionHash\":\"{s}\",\"blockHash\":\"0x{x}\"}}", .{
        transactionHash(number, index), hashOf(number, self.receipts_fork orelse self.forks[number]),
    });
}

/// `id` is a block number or a block hash.
fn blockJson(self: *const TestChain, arena: Allocator, id: []const u8, full: bool) Allocator.Error![]const u8 {
    const requested = std.fmt.parseInt(u64, if (id.len == 66) id[64..] else id[2..], 16) catch unreachable;
    if (requested > self.head) return "null";
    const number = self.answer_with_number orelse requested;
    const reported = if (id.len == 66) self.parent_number orelse number else number;
    const parent: primitives.Hash.Hash = if (number == 0) @splat(0) else hashOf(number - 1, self.forks[number - 1]);
    const open = if (full) "{\"hash\":" else "";
    const end = if (full) "}" else "";
    return std.fmt.allocPrint(
        arena,
        "{{\"number\":\"0x{x}\",\"hash\":\"0x{x}\",\"parentHash\":\"0x{x}\",\"timestamp\":\"0x{x}\"," ++
            "\"transactions\":[{s}\"{s}\"{s},{s}\"{s}\"{s}]}}",
        .{
            reported,                   hashOf(number, self.forks[number]),
            parent,                     number * 12,
            open,                       transactionHash(number, 0),
            end,                        open,
            transactionHash(number, 1), end,
        },
    );
}
