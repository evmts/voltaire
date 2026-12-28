//! Fetches blocks and receipts, and retries failures with exponential backoff.
//!
//! Safe to use from several tasks if the allocator is thread-safe.

const std = @import("std");
const primitives = @import("primitives");
const provider_mod = @import("provider");
const LightBlock = @import("LightBlock.zig");
const StreamBlock = @import("StreamBlock.zig");
const Provider = provider_mod.Provider;
const Response = provider_mod.Response;
const Allocator = std.mem.Allocator;
const Io = std.Io;

const BlockFetcher = @This();

io: Io,
provider: Provider,
retry: RetryOptions = .{},
/// Cleared when the node does not implement `eth_getBlockReceipts`.
block_receipts_supported: std.atomic.Value(bool) = .init(true),

/// Requests that run at the same time.
const max_concurrency = 8;

pub const Include = enum {
    /// Header and transaction hashes.
    header,
    /// Header and full transactions.
    transactions,
    /// Header, full transactions and receipts.
    receipts,
};

pub const RetryOptions = struct {
    /// Attempts for each request, including the first. Zero counts as one.
    max_attempts: u32 = 3,
    /// Wait before the second attempt. Doubles after each attempt.
    initial_delay: Io.Duration = .fromSeconds(1),
    max_delay: Io.Duration = .fromSeconds(30),
};

pub const Error = Provider.QueryError || error{
    BlockNotFound,
    /// The node has no receipt for a transaction of the block. This can happen
    /// for a moment after a new block or a reorg.
    ReceiptNotFound,
    /// The receipts do not belong to the transactions of the block.
    InvalidReceipts,
    /// The node returned a malformed block, or a different one.
    InvalidBlock,
    /// The node refused because the range is too large, or limits requests.
    BlockRangeTooLarge,
    MethodNotFound,
};

/// Fetch a block by number. The caller must call `deinit` on the result.
pub fn fetchBlock(self: *BlockFetcher, gpa: Allocator, number: u64, include: Include) Error!StreamBlock {
    const tag: provider_mod.BlockTag = .{ .number = number };
    const block = try self.fetch(gpa, "eth_getBlockByNumber", .{ tag, include != .header }, include);
    errdefer block.deinit();
    if (block.light.number != number) return error.InvalidBlock;
    return block;
}

/// Fetch a block by hash. The caller must call `deinit` on the result.
pub fn fetchBlockByHash(
    self: *BlockFetcher,
    gpa: Allocator,
    hash: primitives.Hash.Hash,
    include: Include,
) Error!StreamBlock {
    const text = "0x" ++ std.fmt.bytesToHex(hash, .lower);
    const block = try self.fetch(gpa, "eth_getBlockByHash", .{ @as([]const u8, text), include != .header }, include);
    errdefer block.deinit();
    if (!std.mem.eql(u8, &block.light.hash, &hash)) return error.InvalidBlock;
    return block;
}

/// Add one receipt for each transaction to a block. Asks for each receipt
/// separately if the node does not implement `eth_getBlockReceipts`. Does
/// nothing if the block has its receipts.
pub fn fetchBlockReceipts(self: *BlockFetcher, gpa: Allocator, block: *StreamBlock) Error!void {
    const transactions = switch (block.json.object.get("transactions") orelse .null) {
        .array => |array| array.items,
        else => return error.InvalidBlock,
    };
    if (block.receipts.len == transactions.len) return;
    if (self.block_receipts_supported.load(.monotonic)) {
        const text = "0x" ++ std.fmt.bytesToHex(block.light.hash, .lower);
        if (self.request(gpa, "eth_getBlockReceipts", .{@as([]const u8, text)}, error.BlockNotFound)) |response| {
            errdefer response.deinit();
            const receipts: []const std.json.Value = switch (response.outcome.result) {
                .array => |array| array.items,
                else => return error.InvalidResponse,
            };
            try checkReceipts(block.light.hash, transactions, receipts);
            block.receipt_responses = try block.response.arena.allocator().dupe(Response, &.{response});
            block.receipts = receipts;
            return;
        } else |err| switch (err) {
            error.MethodNotFound => self.block_receipts_supported.store(false, .monotonic),
            else => return err,
        }
    }
    try self.fetchEachReceipt(gpa, block, transactions);
}

/// Check that receipts are complete and in order, and belong to the block. A
/// node can lose the block or move a transaction to another one between requests.
fn checkReceipts(
    block_hash: primitives.Hash.Hash,
    transactions: []const std.json.Value,
    receipts: []const std.json.Value,
) error{InvalidReceipts}!void {
    if (receipts.len != transactions.len) return error.InvalidReceipts;
    for (transactions, receipts) |transaction, receipt| {
        if (receipt != .object) return error.InvalidReceipts;
        const expected = LightBlock.parseHash(transactionHash(transaction)) catch return error.InvalidReceipts;
        const actual = LightBlock.parseHash(receipt.object.get("transactionHash")) catch return error.InvalidReceipts;
        const parent = LightBlock.parseHash(receipt.object.get("blockHash")) catch return error.InvalidReceipts;
        if (!std.mem.eql(u8, &expected, &actual) or !std.mem.eql(u8, &parent, &block_hash)) return error.InvalidReceipts;
    }
}

/// Blocks hold transaction hashes, or transactions with a `hash`.
fn transactionHash(transaction: std.json.Value) ?std.json.Value {
    return if (transaction == .object) transaction.object.get("hash") else transaction;
}

/// Fetch an inclusive range of blocks, in order. Empty if `to` is below `from`.
/// The caller owns the result.
pub fn fetchRange(self: *BlockFetcher, gpa: Allocator, from: u64, to: u64, include: Include) Error![]StreamBlock {
    if (to < from) return gpa.alloc(StreamBlock, 0);
    const count = std.math.cast(usize, (to - from) +| 1) orelse return error.OutOfMemory;
    const slots = try gpa.alloc(?StreamBlock, count);
    defer gpa.free(slots);
    @memset(slots, null);
    errdefer for (slots) |slot| if (slot) |block| block.deinit();

    const Job = struct {
        fetcher: *BlockFetcher,
        gpa: Allocator,
        from: u64,
        include: Include,
        slots: []?StreamBlock,

        fn run(job: @This(), index: usize) Error!void {
            job.slots[index] = try job.fetcher.fetchBlock(job.gpa, job.from + index, job.include);
        }
    };
    try forEach(self.io, count, Job{ .fetcher = self, .gpa = gpa, .from = from, .include = include, .slots = slots });

    const blocks = try gpa.alloc(StreamBlock, count);
    for (blocks, slots) |*block, slot| block.* = slot.?;
    return blocks;
}

fn fetch(self: *BlockFetcher, gpa: Allocator, method: []const u8, params: anytype, include: Include) Error!StreamBlock {
    const response = try self.request(gpa, method, params, error.BlockNotFound);
    var block: StreamBlock = .{
        .response = response,
        .json = response.outcome.result,
        .light = LightBlock.fromJson(response.outcome.result) catch |err| {
            response.deinit();
            return err;
        },
    };
    errdefer block.deinit();
    if (include == .receipts) try self.fetchBlockReceipts(gpa, &block);
    return block;
}

fn fetchEachReceipt(
    self: *BlockFetcher,
    gpa: Allocator,
    block: *StreamBlock,
    transactions: []const std.json.Value,
) Error!void {
    const slots = try gpa.alloc(?Response, transactions.len);
    defer gpa.free(slots);
    @memset(slots, null);
    errdefer for (slots) |slot| if (slot) |response| response.deinit();

    const Job = struct {
        fetcher: *BlockFetcher,
        gpa: Allocator,
        transactions: []const std.json.Value,
        slots: []?Response,

        fn run(job: @This(), index: usize) Error!void {
            const hash = transactionHash(job.transactions[index]) orelse return error.InvalidBlock;
            job.slots[index] = try job.fetcher.request(
                job.gpa,
                "eth_getTransactionReceipt",
                .{hash},
                error.ReceiptNotFound,
            );
        }
    };
    try forEach(self.io, transactions.len, Job{ .fetcher = self, .gpa = gpa, .transactions = transactions, .slots = slots });

    const arena = block.response.arena.allocator();
    const responses = try arena.alloc(Response, slots.len);
    const receipts = try arena.alloc(std.json.Value, slots.len);
    for (responses, receipts, slots) |*response, *receipt, slot| {
        response.* = slot.?;
        receipt.* = response.outcome.result;
    }
    try checkReceipts(block.light.hash, transactions, receipts);
    block.receipt_responses = responses;
    block.receipts = receipts;
}

/// Send a request until the node returns a result. A null result is `null_error`.
fn request(
    self: *BlockFetcher,
    gpa: Allocator,
    method: []const u8,
    params: anytype,
    null_error: Error,
) Error!Response {
    var delay = self.retry.initial_delay;
    var attempt: u32 = 1;
    while (true) : (attempt += 1) {
        const response = try self.provider.request(gpa, method, params);
        var permanent = false;
        const err: Error = switch (response.outcome) {
            .result => |result| if (result != .null) return response else null_error,
            .err => |err| blk: {
                permanent = err.isMethodNotFound() or err.code == provider_mod.RpcError.Code.invalid_params;
                if (err.isMethodNotFound()) break :blk error.MethodNotFound;
                break :blk if (err.isBlockRangeTooLarge()) error.BlockRangeTooLarge else error.RpcError;
            },
        };
        response.deinit();
        if (permanent or attempt >= self.retry.max_attempts) return err;
        try self.io.sleep(delay, .awake);
        delay = nextDelay(delay, self.retry.max_delay);
    }
}

fn nextDelay(delay: Io.Duration, max_delay: Io.Duration) Io.Duration {
    return .fromNanoseconds(@min(delay.nanoseconds *| 2, max_delay.nanoseconds));
}

/// Call `job.run(index)` for every index, a few at a time. The first error
/// cancels the calls that are still running.
fn forEach(io: Io, count: usize, job: anytype) Error!void {
    const Worker = struct {
        fn run(next: *std.atomic.Value(usize), total: usize, inner: @TypeOf(job)) Error!void {
            while (true) {
                const index = next.fetchAdd(1, .monotonic);
                if (index >= total) return;
                try inner.run(index);
            }
        }
    };
    const Finished = union(enum) { worker: Error!void };
    var next: std.atomic.Value(usize) = .init(0);
    var buffer: [max_concurrency]Finished = undefined;
    var workers: Io.Select(Finished) = .init(io, &buffer);
    defer workers.cancelDiscard();
    const worker_count = @min(max_concurrency, count);
    for (0..worker_count) |_| workers.async(.worker, Worker.run, .{ &next, count, job });
    for (0..worker_count) |_| try (try workers.await()).worker;
}

const TestChain = @import("test_chain.zig");

fn testFetcher(chain: *TestChain) BlockFetcher {
    return .{
        .io = std.testing.io,
        .provider = chain.provider(),
        .retry = .{ .max_attempts = 3, .initial_delay = .zero },
    };
}

test "fetches blocks by number and by hash with the requested content" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 9 };
    var fetcher = testFetcher(&chain);
    for ([_]Include{ .header, .transactions, .receipts }) |include| {
        const by_number = try fetcher.fetchBlock(gpa, 5, include);
        defer by_number.deinit();
        const by_hash = try fetcher.fetchBlockByHash(gpa, TestChain.hashOf(5, 0), include);
        defer by_hash.deinit();
        try std.testing.expectEqual(by_number.light, by_hash.light);
        try std.testing.expectEqual(LightBlock{
            .number = 5,
            .hash = TestChain.hashOf(5, 0),
            .parent_hash = TestChain.hashOf(4, 0),
            .timestamp = 60,
        }, by_number.light);
        const transaction = by_number.json.object.get("transactions").?.array.items[1];
        try std.testing.expectEqual(include == .header, transaction == .string);
        try expectReceipts(by_number, if (include == .receipts) &.{ 0, 1 } else &.{});
        try expectReceipts(by_hash, if (include == .receipts) &.{ 0, 1 } else &.{});
    }
}

fn expectReceipts(block: StreamBlock, indexes: []const u8) !void {
    try std.testing.expectEqual(indexes.len, block.receipts.len);
    for (indexes, block.receipts) |index, receipt| {
        const expected = TestChain.transactionHash(block.light.number, index);
        try std.testing.expectEqualStrings(&expected, receipt.object.get("transactionHash").?.string);
    }
}

test "falls back to single receipts once" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 9, .block_receipts = .unsupported };
    var fetcher = testFetcher(&chain);
    for (3..5) |number| {
        const block = try fetcher.fetchBlock(gpa, number, .receipts);
        defer block.deinit();
        try expectReceipts(block, &.{ 0, 1 });
    }
    try std.testing.expectEqual(@as(usize, 1), chain.countOf("eth_getBlockReceipts"));
    try std.testing.expectEqual(@as(usize, 4), chain.countOf("eth_getTransactionReceipt"));
}

test "rejects receipts that are missing or belong to another block" {
    const gpa = std.testing.allocator;
    const cases = [_]struct { TestChain, Error }{
        .{ .{ .head = 9, .block_receipts = .missing }, error.BlockNotFound },
        .{ .{ .head = 9, .block_receipts = .truncated }, error.InvalidReceipts },
        .{ .{ .head = 9, .receipts_fork = 1 }, error.InvalidReceipts },
        .{ .{ .head = 9, .block_receipts = .unsupported, .missing_receipt = 0 }, error.ReceiptNotFound },
        .{ .{ .head = 9, .block_receipts = .unsupported, .receipts_fork = 1 }, error.InvalidReceipts },
    };
    for (cases) |case| {
        var chain = case[0];
        var fetcher = testFetcher(&chain);
        try std.testing.expectError(case[1], fetcher.fetchBlock(gpa, 3, .receipts));
    }
}

test "fetchBlockReceipts asks once" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 9 };
    var fetcher = testFetcher(&chain);
    var block = try fetcher.fetchBlock(gpa, 3, .header);
    defer block.deinit();
    for (0..2) |_| try fetcher.fetchBlockReceipts(gpa, &block);
    try expectReceipts(block, &.{ 0, 1 });
    try std.testing.expectEqual(@as(usize, 1), chain.countOf("eth_getBlockReceipts"));
}

test "retries failures up to the limit" {
    const gpa = std.testing.allocator;
    const cases = [_]struct { TestChain.Failure, Error, usize }{
        .{ .{ .count = 9, .code = -32000, .message = "busy" }, error.RpcError, 3 },
        .{ .{ .count = 9, .code = -32005, .message = "limit exceeded" }, error.BlockRangeTooLarge, 3 },
        .{ .{ .count = 9, .code = -32601, .message = "method not found" }, error.MethodNotFound, 1 },
        .{ .{ .count = 9, .code = -32602, .message = "invalid argument" }, error.RpcError, 1 },
    };
    for (cases) |case| {
        var chain: TestChain = .{ .head = 9, .failure = case[0] };
        var fetcher = testFetcher(&chain);
        try std.testing.expectError(case[1], fetcher.fetchBlock(gpa, 1, .header));
        try std.testing.expectEqual(case[2], chain.countOf("eth_getBlockByNumber"));
    }

    var chain: TestChain = .{ .head = 9, .failure = .{ .count = 2, .code = -32000, .message = "busy" } };
    var fetcher = testFetcher(&chain);
    (try fetcher.fetchBlock(gpa, 1, .header)).deinit();

    // A block past the head is null.
    chain.requests = @splat(0);
    try std.testing.expectError(error.BlockNotFound, fetcher.fetchBlock(gpa, 10, .header));
    try std.testing.expectEqual(@as(usize, 3), chain.countOf("eth_getBlockByNumber"));
}

test "nextDelay doubles up to the maximum" {
    var delay: Io.Duration = .fromSeconds(1);
    for ([_]i64{ 2, 4, 8, 16, 30, 30 }) |seconds| {
        delay = nextDelay(delay, .fromSeconds(30));
        try std.testing.expectEqual(seconds, delay.toSeconds());
    }
}

test "rejects a block that was not asked for" {
    var chain: TestChain = .{ .head = 9, .answer_with_number = 2 };
    var fetcher = testFetcher(&chain);
    try std.testing.expectError(error.InvalidBlock, fetcher.fetchBlock(std.testing.allocator, 1, .header));
    try std.testing.expectError(
        error.InvalidBlock,
        fetcher.fetchBlockByHash(std.testing.allocator, TestChain.hashOf(1, 0), .header),
    );
}

test "fetchRange keeps order and frees everything when one block fails" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 40 };
    var fetcher = testFetcher(&chain);
    const blocks = try fetcher.fetchRange(gpa, 0, 40, .receipts);
    defer {
        for (blocks) |block| block.deinit();
        gpa.free(blocks);
    }
    for (blocks, 0..) |block, number| try std.testing.expectEqual(@as(u64, number), block.light.number);
    try std.testing.expectError(error.BlockNotFound, fetcher.fetchRange(gpa, 30, 45, .receipts));
    try std.testing.expectEqual(@as(usize, 0), (try fetcher.fetchRange(gpa, 5, 4, .header)).len);
}
