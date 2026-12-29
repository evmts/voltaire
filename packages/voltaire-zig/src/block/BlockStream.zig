//! Streams blocks from a node: a fixed range, or the head of the chain.

const std = @import("std");
const primitives = @import("primitives");
const provider_mod = @import("provider");
const BlockFetcher = @import("BlockFetcher.zig");
const LightBlock = @import("LightBlock.zig");
const StreamBlock = @import("StreamBlock.zig");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const BlockStream = @This();

gpa: Allocator,
fetcher: BlockFetcher,

/// `gpa` must be thread-safe. It holds the blocks.
pub fn init(gpa: Allocator, io: Io, provider: provider_mod.Provider) BlockStream {
    return .{ .gpa = gpa, .fetcher = .{ .io = io, .provider = provider } };
}

/// Consecutive canonical blocks, oldest first.
pub const Blocks = struct {
    blocks: []StreamBlock,
    /// Latest block number the node reported.
    chain_head: u64,

    pub fn deinit(self: Blocks, gpa: Allocator) void {
        freeBlocks(gpa, self.blocks);
    }
};

/// The chain replaced blocks that `Watch` had already returned.
pub const Reorg = struct {
    /// Blocks to undo, newest first.
    removed: []LightBlock,
    /// Blocks to apply, oldest first.
    added: []StreamBlock,
    /// Last block that both chains share.
    common_ancestor: LightBlock,
    /// Latest block number the node reported.
    chain_head: u64,

    pub fn deinit(self: Reorg, gpa: Allocator) void {
        gpa.free(self.removed);
        freeBlocks(gpa, self.added);
    }
};

pub const Event = union(enum) {
    blocks: Blocks,
    reorg: Reorg,

    pub fn deinit(self: Event, gpa: Allocator) void {
        switch (self) {
            inline else => |event| event.deinit(gpa),
        }
    }
};

fn freeBlocks(gpa: Allocator, blocks: []StreamBlock) void {
    for (blocks) |block| block.deinit();
    gpa.free(blocks);
}

pub const BackfillOptions = struct {
    from_block: u64,
    /// Inclusive.
    to_block: u64,
    include: BlockFetcher.Include = .header,
    /// Blocks in the first batch. Later batches grow up to twice this size.
    chunk_size: usize = 100,
    /// Smallest batch to try when the node says that the range is too large.
    min_chunk_size: usize = 10,
};

/// Fetch a range of blocks that no longer change. Does not detect reorgs.
pub fn backfill(self: *BlockStream, options: BackfillOptions) error{InvalidChunkSize}!Backfill {
    if (options.chunk_size == 0 or options.min_chunk_size == 0) return error.InvalidChunkSize;
    return .{
        .stream = self,
        .options = options,
        .next_block = options.from_block,
        .chunk_size = options.chunk_size,
    };
}

pub const Backfill = struct {
    stream: *BlockStream,
    options: BackfillOptions,
    /// Null when the range is complete.
    next_block: ?u64,
    chunk_size: usize,
    /// Batches fetched since the size last changed.
    successes: u32 = 0,
    chain_head: ?u64 = null,

    const successes_before_growth = 5;

    /// Next batch, or null when the range is complete. After an error, call
    /// again to retry the same batch. The caller must call `deinit` on the result.
    pub fn next(self: *Backfill) BlockFetcher.Error!?Blocks {
        const from = self.next_block orelse return null;
        const last = self.options.to_block;
        if (from > last) return null;
        const gpa = self.stream.gpa;
        const fetcher = &self.stream.fetcher;
        const chain_head = self.chain_head orelse try fetcher.provider.getBlockNumber(gpa);
        self.chain_head = chain_head;

        while (true) {
            const to = @min(last, from +| (self.chunk_size - 1));
            const blocks = fetcher.fetchRange(gpa, from, to, self.options.include) catch |err| {
                if (err != error.BlockRangeTooLarge or self.chunk_size <= self.options.min_chunk_size) return err;
                self.chunk_size = @max(self.chunk_size / 2, self.options.min_chunk_size);
                self.successes = 0;
                continue;
            };
            self.next_block = if (to == last) null else to + 1;
            self.grow();
            return .{ .blocks = blocks, .chain_head = chain_head };
        }
    }

    fn grow(self: *Backfill) void {
        self.successes += 1;
        if (self.successes < successes_before_growth) return;
        self.successes = 0;
        self.chunk_size = @min(self.chunk_size +| self.chunk_size / 4, self.options.chunk_size *| 2);
    }
};

pub const WatchOptions = struct {
    /// First block to return. Defaults to the current head.
    from_block: ?u64 = null,
    include: BlockFetcher.Include = .header,
    polling_interval: Io.Duration = .fromSeconds(1),
    /// Blocks to remember for reorg detection, and to fetch at once when behind.
    /// A deeper reorg is `error.UnrecoverableReorg`. A new watch remembers only
    /// its first block. Zero counts as one.
    max_queued_blocks: usize = 50,
    /// Polls that may fail in a row before `Watch.next` returns the error. Zero
    /// counts as one.
    max_failures: u32 = 10,
};

/// Follow the chain by polling.
pub fn watch(self: *BlockStream, options: WatchOptions) Watch {
    var checked = options;
    checked.max_queued_blocks = @max(1, options.max_queued_blocks);
    return .{ .stream = self, .options = checked };
}

pub const Watch = struct {
    stream: *BlockStream,
    options: WatchOptions,
    /// Canonical blocks already returned, oldest first.
    tracked: std.ArrayList(LightBlock) = .empty,
    /// Latest head, waiting for the blocks below it.
    head: ?StreamBlock = null,
    /// Fetched blocks between the last tracked block and the head.
    gap: std.Deque(StreamBlock) = .empty,
    chain_head: u64 = 0,
    polled: bool = false,
    /// Polls that failed since the last one that worked.
    failures: u32 = 0,

    pub const Error = BlockFetcher.Error || error{
        /// The chain replaced more blocks than the watch remembers. Start a new
        /// watch from a block that you know is final.
        UnrecoverableReorg,
    };

    pub fn deinit(self: *Watch) void {
        self.abandonRound();
        self.gap.deinit(self.stream.gpa);
        self.tracked.deinit(self.stream.gpa);
        self.* = undefined;
    }

    /// Wait for the next event. A node failure is retried on the next poll. It
    /// is returned if it happens before the first event or `max_failures` times
    /// in a row, or if the node lacks a method. After any error but
    /// `UnrecoverableReorg`, call again to continue. The caller must call
    /// `deinit` on the event.
    pub fn next(self: *Watch) Error!Event {
        if (self.tracked.items.len == 0) return self.start();
        while (true) {
            const event = self.advance() catch |err| switch (err) {
                error.OutOfMemory,
                error.Canceled,
                error.ConcurrencyUnavailable,
                error.MethodNotFound,
                error.UnrecoverableReorg,
                => return err,
                else => {
                    self.abandonRound();
                    self.failures += 1;
                    if (self.failures < self.options.max_failures) continue;
                    self.failures = 0;
                    return err;
                },
            };
            if (event) |found| return found;
        }
    }

    fn start(self: *Watch) Error!Event {
        const fetcher = &self.stream.fetcher;
        const gpa = self.stream.gpa;
        self.chain_head = try fetcher.provider.getBlockNumber(gpa);
        const number = self.options.from_block orelse self.chain_head;
        return self.extend(try fetcher.fetchBlock(gpa, number, self.options.include));
    }

    /// Do one step: reconcile a fetched block, fetch missing blocks, or poll.
    fn advance(self: *Watch) Error!?Event {
        if (self.gap.popFront()) |block| return self.reconcile(block);
        const head = self.head orelse {
            try self.poll();
            return null;
        };
        const tip = self.tracked.getLast().number;
        if (head.light.number > tip +| 1) {
            try self.fetchGap(tip + 1, @min(head.light.number - 1, tip +| self.options.max_queued_blocks));
            return null;
        }
        self.head = null;
        return self.reconcile(head);
    }

    fn poll(self: *Watch) Error!void {
        const fetcher = &self.stream.fetcher;
        if (self.polled) try fetcher.io.sleep(self.options.polling_interval, .awake);
        self.polled = true;
        self.chain_head = try fetcher.provider.getBlockNumber(self.stream.gpa);
        self.head = try fetcher.fetchBlock(self.stream.gpa, self.chain_head, self.options.include);
    }

    fn fetchGap(self: *Watch, from: u64, to: u64) Error!void {
        const gpa = self.stream.gpa;
        const blocks = try self.stream.fetcher.fetchRange(gpa, from, to, self.options.include);
        defer gpa.free(blocks);
        self.gap.pushBackSlice(gpa, blocks) catch |err| {
            for (blocks) |block| block.deinit();
            return err;
        };
    }

    fn abandonRound(self: *Watch) void {
        if (self.head) |head| head.deinit();
        self.head = null;
        while (self.gap.popFront()) |block| block.deinit();
    }

    /// Add a block that is at most one above the last tracked block. Takes
    /// ownership of it. Returns null if the block is not news.
    fn reconcile(self: *Watch, block: StreamBlock) Error!?Event {
        // Behind a load balancer, a node that lags can report an older head. If
        // the chain did shrink, the next block to replace a tracked one shows it.
        if (block.light.number < self.tracked.items[0].number or self.indexOf(block.light.hash) != null) {
            block.deinit();
            self.failures = 0;
            return null;
        }
        const tip = self.tracked.getLast();
        const follows_tip = block.light.number == tip.number +| 1 and
            std.mem.eql(u8, &tip.hash, &block.light.parent_hash);
        const event = if (follows_tip) try self.extend(block) else try self.reorganize(block);
        self.failures = 0;
        return event;
    }

    fn extend(self: *Watch, block: StreamBlock) Allocator.Error!Event {
        const gpa = self.stream.gpa;
        errdefer block.deinit();
        const blocks = try gpa.dupe(StreamBlock, &.{block});
        errdefer gpa.free(blocks);
        try self.tracked.append(gpa, block.light);
        self.prune();
        return .{ .blocks = .{ .blocks = blocks, .chain_head = self.chain_head } };
    }

    /// Follow parents of `new_tip` down to a tracked block. Changes nothing
    /// that is tracked until it finds one.
    fn reorganize(self: *Watch, new_tip: StreamBlock) Error!Event {
        const gpa = self.stream.gpa;
        var added: std.ArrayList(StreamBlock) = .empty;
        defer added.deinit(gpa);
        errdefer for (added.items) |block| block.deinit();
        added.append(gpa, new_tip) catch |err| {
            new_tip.deinit();
            return err;
        };

        const ancestor = while (true) {
            const lowest = added.getLast().light;
            if (self.indexOf(lowest.parent_hash)) |index| break index;
            if (lowest.number <= self.tracked.items[0].number or added.items.len >= self.options.max_queued_blocks) {
                return error.UnrecoverableReorg;
            }
            const parent = try self.stream.fetcher.fetchBlockByHash(gpa, lowest.parent_hash, self.options.include);
            added.append(gpa, parent) catch |err| {
                parent.deinit();
                return err;
            };
            if (parent.light.number +| 1 != lowest.number) return error.InvalidBlock;
        };
        std.mem.reverse(StreamBlock, added.items);

        const common_ancestor = self.tracked.items[ancestor];
        const removed = try gpa.dupe(LightBlock, self.tracked.items[ancestor + 1 ..]);
        errdefer gpa.free(removed);
        std.mem.reverse(LightBlock, removed);
        try self.tracked.ensureTotalCapacity(gpa, ancestor + 1 + added.items.len);
        const added_slice = try gpa.dupe(StreamBlock, added.items);

        self.tracked.shrinkRetainingCapacity(ancestor + 1);
        for (added_slice) |block| self.tracked.appendAssumeCapacity(block.light);
        self.prune();
        return .{ .reorg = .{
            .removed = removed,
            .added = added_slice,
            .common_ancestor = common_ancestor,
            .chain_head = self.chain_head,
        } };
    }

    fn indexOf(self: *const Watch, hash: primitives.Hash.Hash) ?usize {
        for (self.tracked.items, 0..) |block, index| {
            if (std.mem.eql(u8, &block.hash, &hash)) return index;
        }
        return null;
    }

    fn prune(self: *Watch) void {
        const excess = self.tracked.items.len -| self.options.max_queued_blocks;
        self.tracked.replaceRangeAssumeCapacity(0, excess, &.{});
    }
};

const TestChain = @import("test_chain.zig");

fn testStream(gpa: Allocator, chain: *TestChain) BlockStream {
    var stream: BlockStream = .init(gpa, std.testing.io, chain.provider());
    stream.fetcher.retry = .{ .max_attempts = 1, .initial_delay = .zero };
    return stream;
}

test "backfill returns every block once, in growing batches" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 60 };
    var stream = testStream(gpa, &chain);
    var history = try stream.backfill(.{ .from_block = 1, .to_block = 60, .chunk_size = 4 });
    var expected: u64 = 1;
    // Five batches of 4, five of 5, five of 6, then what is left.
    for ([_]usize{ 4, 4, 4, 4, 4, 5, 5, 5, 5, 5, 6, 6, 3 }) |size| {
        const batch = (try history.next()).?;
        defer batch.deinit(gpa);
        try std.testing.expectEqual(size, batch.blocks.len);
        try std.testing.expectEqual(@as(u64, 60), batch.chain_head);
        for (batch.blocks) |block| {
            try std.testing.expectEqual(expected, block.light.number);
            expected += 1;
        }
    }
    try std.testing.expectEqual(null, try history.next());
    try std.testing.expectEqual(null, try history.next());
    try std.testing.expectEqual(@as(usize, 1), chain.countOf("eth_blockNumber"));
}

test "backfill growth stops at twice the first batch" {
    var chain: TestChain = .{ .head = 0 };
    var stream = testStream(std.testing.allocator, &chain);
    var history = try stream.backfill(.{ .from_block = 0, .to_block = 0, .chunk_size = 10 });
    for (0..100) |_| history.grow();
    try std.testing.expectEqual(@as(usize, 20), history.chunk_size);
}

test "backfill halves the batch when the range is too large" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 60 };
    var stream = testStream(gpa, &chain);
    chain.failure = .{ .count = 1, .code = -32005, .message = "limit exceeded" };
    var history = try stream.backfill(.{ .from_block = 1, .to_block = 60, .chunk_size = 40, .min_chunk_size = 15 });
    {
        const batch = (try history.next()).?;
        defer batch.deinit(gpa);
        try std.testing.expectEqual(@as(usize, 20), batch.blocks.len);
        try std.testing.expectEqual(@as(u64, 1), batch.blocks[0].light.number);
    }

    // At the minimum, the error reaches the caller, who can try again.
    chain.failure = .{ .count = 1000, .code = -32005, .message = "limit exceeded" };
    try std.testing.expectError(error.BlockRangeTooLarge, history.next());
    try std.testing.expectEqual(@as(usize, 15), history.chunk_size);
    chain.failure.count = 0;
    const batch = (try history.next()).?;
    defer batch.deinit(gpa);
    try std.testing.expectEqual(@as(u64, 21), batch.blocks[0].light.number);
}

test "backfill reports other errors and rejects empty batches" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 9, .failure = .{ .count = 1000, .code = -32000, .message = "busy" } };
    var stream = testStream(gpa, &chain);
    var history = try stream.backfill(.{ .from_block = 0, .to_block = 9 });
    try std.testing.expectError(error.RpcError, history.next());
    try std.testing.expectEqual(@as(usize, 100), history.chunk_size);

    var backwards = try stream.backfill(.{ .from_block = 5, .to_block = 4 });
    try std.testing.expectEqual(null, try backwards.next());
    try std.testing.expectError(error.InvalidChunkSize, stream.backfill(.{ .from_block = 0, .to_block = 1, .chunk_size = 0 }));
    try std.testing.expectError(error.InvalidChunkSize, stream.backfill(.{ .from_block = 0, .to_block = 1, .min_chunk_size = 0 }));
}

const test_watch: WatchOptions = .{ .polling_interval = .zero };

fn expectBlocks(following: *Watch, number: u64, fork: u8) !void {
    const event = try following.next();
    defer event.deinit(following.stream.gpa);
    try std.testing.expectEqual(@as(usize, 1), event.blocks.blocks.len);
    try std.testing.expectEqual(TestChain.hashOf(number, fork), event.blocks.blocks[0].light.hash);
    try std.testing.expectEqual(following.chain_head, event.blocks.chain_head);
}

/// `removed` and `added` are block numbers in the order the event lists them.
fn expectReorg(following: *Watch, ancestor: u64, removed: []const u64, added: []const u64, fork: u8) !void {
    const event = try following.next();
    defer event.deinit(following.stream.gpa);
    try std.testing.expectEqual(ancestor, event.reorg.common_ancestor.number);
    try std.testing.expectEqual(removed.len, event.reorg.removed.len);
    for (removed, event.reorg.removed) |number, block| try std.testing.expectEqual(number, block.number);
    try std.testing.expectEqual(added.len, event.reorg.added.len);
    for (added, event.reorg.added) |number, block| {
        try std.testing.expectEqual(TestChain.hashOf(number, fork), block.light.hash);
    }
}

test "watch starts at the head, then returns new blocks and fills gaps" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 5 };
    var stream = testStream(gpa, &chain);
    var options = test_watch;
    options.max_queued_blocks = 3; // several fetches per gap
    var following = stream.watch(options);
    defer following.deinit();
    try expectBlocks(&following, 5, 0);
    chain.head = 6;
    try expectBlocks(&following, 6, 0);
    chain.head = 16;
    for (7..17) |number| try expectBlocks(&following, number, 0);
    try std.testing.expectEqual(@as(usize, 3), following.tracked.items.len);
}

test "watch starts at the requested block and includes receipts" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 5 };
    var stream = testStream(gpa, &chain);
    var following = stream.watch(.{ .from_block = 3, .include = .receipts, .polling_interval = .zero });
    defer following.deinit();
    for (3..6) |number| {
        const event = try following.next();
        defer event.deinit(gpa);
        const block = event.blocks.blocks[0];
        try std.testing.expectEqual(@as(u64, number), block.light.number);
        try std.testing.expectEqual(@as(usize, 2), block.receipts.len);
        try std.testing.expectEqual(@as(u64, 5), event.blocks.chain_head);
    }
}

test "watch reports reorgs at, above and below the last block" {
    const gpa = std.testing.allocator;
    const Case = struct { first_replaced: u64, head: u64, removed: []const u64, added: []const u64 };
    for ([_]Case{
        // Same height.
        .{ .first_replaced = 9, .head = 9, .removed = &.{9}, .added = &.{9} },
        .{ .first_replaced = 7, .head = 9, .removed = &.{ 9, 8, 7 }, .added = &.{ 7, 8, 9 } },
        // The new chain is one block longer.
        .{ .first_replaced = 8, .head = 10, .removed = &.{ 9, 8 }, .added = &.{ 8, 9, 10 } },
        // The new chain is shorter.
        .{ .first_replaced = 7, .head = 8, .removed = &.{ 9, 8, 7 }, .added = &.{ 7, 8 } },
    }) |case| {
        var chain: TestChain = .{ .head = 5 };
        var stream = testStream(gpa, &chain);
        var following = stream.watch(test_watch);
        defer following.deinit();
        try expectBlocks(&following, 5, 0);
        chain.head = 9;
        for (6..10) |number| try expectBlocks(&following, number, 0);

        @memset(chain.forks[case.first_replaced..], 1);
        chain.head = case.head;
        try expectReorg(&following, case.added[0] - 1, case.removed, case.added, 1);
        // The stream continues on the new chain.
        chain.head = case.head + 1;
        try expectBlocks(&following, case.head + 1, 1);
    }
}

test "watch ignores a head that is behind" {
    const gpa = std.testing.allocator;
    // Among the tracked blocks, and below them.
    for ([_]u64{ 7, 2 }) |lagging_head| {
        var chain: TestChain = .{ .head = 9 };
        var stream = testStream(gpa, &chain);
        var following = stream.watch(.{ .from_block = 5, .polling_interval = .zero, .max_queued_blocks = 4 });
        defer following.deinit();
        for (5..10) |number| try expectBlocks(&following, number, 0);
        chain.lag = .{ .count = 3, .head = lagging_head };
        chain.head = 10;
        try expectBlocks(&following, 10, 0);
        try std.testing.expectEqual(@as(usize, 0), chain.lag.count);
    }
}

test "watch finds a reorg inside a gap" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 5 };
    var stream = testStream(gpa, &chain);
    var following = stream.watch(test_watch);
    defer following.deinit();
    try expectBlocks(&following, 5, 0);
    chain.head = 7;
    for (6..8) |number| try expectBlocks(&following, number, 0);
    @memset(chain.forks[7..], 1);
    chain.head = 10;
    try expectReorg(&following, 6, &.{7}, &.{ 7, 8 }, 1);
    for (9..11) |number| try expectBlocks(&following, number, 1);
}

test "watch reports a reorg that is deeper than it remembers" {
    const gpa = std.testing.allocator;
    for ([_]usize{ 2, 50 }) |max_queued_blocks| {
        var chain: TestChain = .{ .head = 9 };
        var stream = testStream(gpa, &chain);
        var following = stream.watch(.{
            .from_block = 5,
            .polling_interval = .zero,
            .max_queued_blocks = max_queued_blocks,
        });
        defer following.deinit();
        for (5..10) |number| try expectBlocks(&following, number, 0);
        @memset(chain.forks[3..], 1);
        try std.testing.expectError(error.UnrecoverableReorg, following.next());
    }
}

test "watch polls again after node failures" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 5 };
    var stream = testStream(gpa, &chain);
    var following = stream.watch(test_watch);
    defer following.deinit();
    try expectBlocks(&following, 5, 0);
    chain.head = 9;
    chain.failure = .{ .count = 6, .code = -32000, .message = "busy" };
    for (6..10) |number| try expectBlocks(&following, number, 0);
}

test "watch returns failures that do not go away, and can continue" {
    const gpa = std.testing.allocator;
    const cases = [_]struct { TestChain.Failure, Watch.Error, usize }{
        .{ .{ .count = 1000, .code = 4100, .message = "revoked" }, error.RpcError, 3 },
        .{ .{ .count = 1000, .code = -32601, .message = "method not found" }, error.MethodNotFound, 1 },
    };
    for (cases) |case| {
        var chain: TestChain = .{ .head = 5 };
        var stream = testStream(gpa, &chain);
        var following = stream.watch(.{ .polling_interval = .zero, .max_failures = 3 });
        defer following.deinit();
        try expectBlocks(&following, 5, 0);
        chain.head = 6;
        for (0..2) |_| {
            chain.failure = case[0];
            try std.testing.expectError(case[1], following.next());
            try std.testing.expectEqual(1000 - case[2], chain.failure.count);
        }
        chain.failure.count = 0;
        try expectBlocks(&following, 6, 0);
    }
}

test "watch reports a failure before the first block" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 5 };
    var stream = testStream(gpa, &chain);
    var following = stream.watch(.{ .from_block = 6, .polling_interval = .zero });
    defer following.deinit();
    try std.testing.expectError(error.BlockNotFound, following.next());
    chain.head = 6;
    try expectBlocks(&following, 6, 0);
}

test "canceling stops a watch that waits for a block" {
    const io = std.testing.io;
    var chain: TestChain = .{ .head = 5 };
    var stream = testStream(std.testing.allocator, &chain);
    var following = stream.watch(.{ .polling_interval = .fromSeconds(60) });
    defer following.deinit();
    try expectBlocks(&following, 5, 0);
    var task = try io.concurrent(Watch.next, .{&following});
    try io.sleep(.fromMilliseconds(20), .awake);
    try std.testing.expectError(error.Canceled, task.cancel(io));
}

test "watch rejects a parent with an impossible number" {
    const gpa = std.testing.allocator;
    var chain: TestChain = .{ .head = 5 };
    var stream = testStream(gpa, &chain);
    var following = stream.watch(.{ .polling_interval = .zero, .max_failures = 1 });
    defer following.deinit();
    for (5..8) |number| {
        chain.head = number;
        try expectBlocks(&following, number, 0);
    }
    @memset(chain.forks[6..], 1);
    chain.parent_number = std.math.maxInt(u64);
    try std.testing.expectError(error.InvalidBlock, following.next());
}

fn watchUnderOom(gpa: Allocator) !void {
    var chain: TestChain = .{ .head = 5 };
    var stream = testStream(gpa, &chain);
    var following = stream.watch(.{ .include = .receipts, .polling_interval = .zero, .max_queued_blocks = 1 });
    defer following.deinit();
    (try following.next()).deinit(gpa);
    chain.head = 7;
    (try following.next()).deinit(gpa);
    (try following.next()).deinit(gpa);
    chain.forks[7] = 1;
    _ = following.next() catch |err| switch (err) {
        error.UnrecoverableReorg => return,
        else => return err,
    };
    return error.ReorgNotDetected;
}

fn reorgUnderOom(gpa: Allocator) !void {
    var chain: TestChain = .{ .head = 5 };
    var stream = testStream(gpa, &chain);
    var following = stream.watch(.{ .from_block = 4, .include = .receipts, .polling_interval = .zero });
    defer following.deinit();
    (try following.next()).deinit(gpa);
    (try following.next()).deinit(gpa);
    chain.forks[5] = 1;
    chain.head = 6;
    (try following.next()).deinit(gpa);
}

test "watch frees everything when an allocation fails" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, watchUnderOom, .{});
    try std.testing.checkAllAllocationFailures(std.testing.allocator, reorgUnderOom, .{});
}
