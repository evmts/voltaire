//! BlockStore - Local storage for blocks with canonical chain tracking
//!
//! Provides core block storage functionality:
//! - Block storage by hash (all blocks, including orphans)
//! - Canonical chain mapping (block number -> hash)
//! - Parent hash linkage validation
//! - Block number sequence validation
//! - Orphan tracking for blocks without parents
//!
//! ## Architecture
//! - blocks: Map<Hash, Block> - All blocks (canonical + orphans)
//! - canonical_chain: Map<u64, Hash> - Block number -> canonical hash
//! - orphans: Set<Hash> - Blocks without known parents
//!
//! ## Usage
//! ```zig
//! const BlockStore = @import("blockchain").BlockStore;
//!
//! var store = try BlockStore.init(allocator);
//! defer store.deinit();
//!
//! // Put block (validates parent linkage)
//! try store.putBlock(block);
//!
//! // Get by hash
//! const block = store.getBlock(hash);
//!
//! // Get canonical block by number
//! const block = store.getBlockByNumber(12345);
//!
//! // Set canonical head
//! try store.setCanonicalHead(block_hash);
//! ```

const std = @import("std");
const primitives = @import("primitives");
const Block = primitives.Block;
const Hash = primitives.Hash;

/// Keep the head cache coherent even when callers edit the index directly.
/// Use put/remove for writes. A count cannot distinguish e.g. {0, 1} from
/// {1, 2}, and the backing map cannot notify the store about mutations.
const CanonicalChain = struct {
    const Map = std.AutoHashMap(u64, Hash.Hash);
    entries: Map,
    head_dirty: bool = false,

    pub fn put(self: *CanonicalChain, number: u64, hash: Hash.Hash) !void {
        try self.entries.put(number, hash);
        self.head_dirty = true;
    }

    pub fn remove(self: *CanonicalChain, number: u64) bool {
        if (!self.entries.remove(number)) return false;
        self.head_dirty = true;
        return true;
    }

    pub fn get(self: *const CanonicalChain, number: u64) ?Hash.Hash {
        return self.entries.get(number);
    }

    pub fn contains(self: *const CanonicalChain, number: u64) bool {
        return self.entries.contains(number);
    }

    pub fn count(self: *const CanonicalChain) Map.Size {
        return self.entries.count();
    }

    pub fn keyIterator(self: *const CanonicalChain) Map.KeyIterator {
        return self.entries.keyIterator();
    }
};

/// BlockStore - Local block storage with canonical chain tracking
pub const BlockStore = struct {
    allocator: std.mem.Allocator,

    /// All blocks by hash (canonical + orphans)
    blocks: std.AutoHashMap(Hash.Hash, Block.Block),

    /// Canonical chain (block number -> hash)
    canonical_chain: CanonicalChain,

    /// Orphan blocks (no known parent)
    orphans: std.AutoHashMap(Hash.Hash, void),

    /// Cached canonical head block number for O(1) lookup
    head_number: ?u64,

    pub fn init(allocator: std.mem.Allocator) !BlockStore {
        return .{
            .allocator = allocator,
            .blocks = std.AutoHashMap(Hash.Hash, Block.Block).init(allocator),
            .canonical_chain = .{ .entries = CanonicalChain.Map.init(allocator) },
            .orphans = std.AutoHashMap(Hash.Hash, void).init(allocator),
            .head_number = null,
        };
    }

    pub fn deinit(self: *BlockStore) void {
        // BlockBody uses const slices, no need to free
        self.blocks.deinit();
        self.canonical_chain.entries.deinit();
        self.orphans.deinit();
    }

    /// Get block by hash (checks both canonical and orphans)
    pub fn getBlock(self: *BlockStore, block_hash: Hash.Hash) ?Block.Block {
        return self.blocks.get(block_hash);
    }

    /// Borrow pointer to stored block by hash without copying the Block struct.
    pub fn getBlockPtr(self: *const BlockStore, block_hash: Hash.Hash) ?*const Block.Block {
        return self.blocks.getPtr(block_hash);
    }

    /// Get block by number (canonical chain only)
    pub fn getBlockByNumber(self: *BlockStore, number: u64) ?Block.Block {
        const hash = self.canonical_chain.get(number) orelse return null;
        return self.blocks.get(hash);
    }

    /// Get canonical hash for block number
    pub fn getCanonicalHash(self: *BlockStore, number: u64) ?Hash.Hash {
        return self.canonical_chain.get(number);
    }

    /// Check if block exists by hash
    pub fn hasBlock(self: *BlockStore, block_hash: Hash.Hash) bool {
        return self.blocks.contains(block_hash);
    }

    /// Check if block is orphan
    pub fn isOrphan(self: *BlockStore, block_hash: Hash.Hash) bool {
        return self.orphans.contains(block_hash);
    }

    /// Put block in storage (validates parent linkage)
    pub fn putBlock(self: *BlockStore, block: Block.Block) !void {
        const block_hash = block.hash;
        const block_number = block.header.number;
        const parent_hash = block.header.parent_hash;

        // Check if block already exists
        if (self.blocks.contains(block_hash)) {
            return; // Already have this block
        }

        // Validate parent exists (unless genesis)
        const is_genesis = block_number == 0;
        const has_parent = self.blocks.contains(parent_hash);

        if (!is_genesis and !has_parent) {
            // Mark as orphan
            try self.orphans.put(block_hash, {});
        }

        // Store block
        try self.blocks.put(block_hash, block);

        // If not orphan, check for orphan resolution
        if (!self.orphans.contains(block_hash)) {
            try self.resolveOrphans(block_hash);
        }
    }

    /// Transitively resolve orphans whose parent chain is now connected
    fn resolveOrphans(self: *BlockStore, root_parent_hash: Hash.Hash) !void {
        if (self.orphans.count() == 0) return;
        var queue = std.ArrayList(Hash.Hash).empty;
        defer queue.deinit(self.allocator);
        try queue.append(self.allocator, root_parent_hash);

        var head: usize = 0;
        while (head < queue.items.len) : (head += 1) {
            const parent_hash = queue.items[head];
            const start = queue.items.len;

            var it = self.orphans.keyIterator();
            while (it.next()) |orphan_hash| {
                if (self.blocks.get(orphan_hash.*)) |orphan_block| {
                    if (std.mem.eql(u8, &orphan_block.header.parent_hash, &parent_hash)) {
                        try queue.append(self.allocator, orphan_hash.*);
                    }
                }
            }

            for (queue.items[start..]) |resolved_hash| {
                _ = self.orphans.remove(resolved_hash);
            }
        }
    }

    /// Set canonical head (makes block and ancestors canonical, pruning any stale
    /// canonical heights above the new head when reorging to a shorter fork).
    pub fn setCanonicalHead(self: *BlockStore, head_hash: Hash.Hash) !void {
        const head_block = self.blocks.get(head_hash) orelse return error.BlockNotFound;

        // Validate not orphan
        if (self.orphans.contains(head_hash)) {
            return error.CannotSetOrphanAsHead;
        }

        const new_head_number = head_block.header.number;

        // Prune stale canonical heights > new_head_number (e.g. reorg to shorter fork)
        if (self.getHeadBlockNumber()) |old_head| {
            var height = old_head;
            while (height > new_head_number) : (height -= 1) {
                _ = self.canonical_chain.remove(height);
            }
        }

        // Stop at the first canonical ancestor so sequential appends take O(1).
        var current_hash = head_hash;
        var current_number = new_head_number;

        while (true) {
            if (self.canonical_chain.get(current_number)) |existing| {
                if (std.mem.eql(u8, &existing, &current_hash)) break;
            }
            const block = self.blocks.get(current_hash) orelse break;

            // Set as canonical
            try self.canonical_chain.put(current_number, current_hash);

            // Stop at genesis
            if (current_number == 0) break;

            // Move to parent
            current_hash = block.header.parent_hash;
            current_number -= 1;
        }

        self.head_number = new_head_number;
        self.canonical_chain.head_dirty = false;
    }

    /// O(1) after setCanonicalHead or a read. Direct index writes require
    /// one scan to recover the head, including for a sparse chain.
    pub fn getHeadBlockNumber(self: *BlockStore) ?u64 {
        if (!self.canonical_chain.head_dirty) return self.head_number;
        var max_number: ?u64 = null;
        var it = self.canonical_chain.keyIterator();
        while (it.next()) |number| {
            if (max_number == null or number.* > max_number.?) {
                max_number = number.*;
            }
        }
        self.head_number = max_number;
        self.canonical_chain.head_dirty = false;
        return max_number;
    }

    /// Get total blocks count
    pub fn blockCount(self: *BlockStore) usize {
        return self.blocks.count();
    }

    /// Get orphan count
    pub fn orphanCount(self: *BlockStore) usize {
        return self.orphans.count();
    }

    /// Get canonical chain length
    pub fn canonicalChainLength(self: *BlockStore) usize {
        return self.canonical_chain.count();
    }
};

// ============================================================================
// Tests
// ============================================================================

test "BlockStore - init and deinit" {
    const allocator = std.testing.allocator;
    var store = try BlockStore.init(allocator);
    defer store.deinit();

    try std.testing.expectEqual(@as(usize, 0), store.blockCount());
}

test "BlockStore - put and get genesis block" {
    const allocator = std.testing.allocator;
    var store = try BlockStore.init(allocator);
    defer store.deinit();

    const genesis = try Block.genesis(1, allocator);
    const genesis_hash = genesis.hash;

    try store.putBlock(genesis);

    try std.testing.expectEqual(@as(usize, 1), store.blockCount());
    try std.testing.expect(store.hasBlock(genesis_hash));
    try std.testing.expect(!store.isOrphan(genesis_hash));

    const retrieved = store.getBlock(genesis_hash);
    try std.testing.expect(retrieved != null);
    try std.testing.expectEqual(@as(u64, 0), retrieved.?.header.number);
}

test "BlockStore - put block with missing parent marks as orphan" {
    const allocator = std.testing.allocator;
    var store = try BlockStore.init(allocator);
    defer store.deinit();

    // Create block with non-existent parent
    var header = primitives.BlockHeader.init();
    header.number = 5;
    header.parent_hash = Hash.Hash{ 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99 };

    const body = primitives.BlockBody.init();
    const block = try Block.from(&header, &body, allocator);
    const block_hash = block.hash;

    try store.putBlock(block);

    try std.testing.expectEqual(@as(usize, 1), store.blockCount());
    try std.testing.expectEqual(@as(usize, 1), store.orphanCount());
    try std.testing.expect(store.isOrphan(block_hash));
}

test "BlockStore - get by number returns canonical block only" {
    const allocator = std.testing.allocator;
    var store = try BlockStore.init(allocator);
    defer store.deinit();

    const genesis = try Block.genesis(1, allocator);
    try store.putBlock(genesis);
    try store.setCanonicalHead(genesis.hash);

    const retrieved = store.getBlockByNumber(0);
    try std.testing.expect(retrieved != null);
    try std.testing.expectEqual(@as(u64, 0), retrieved.?.header.number);
}

test "BlockStore - setCanonicalHead rejects orphans" {
    const allocator = std.testing.allocator;
    var store = try BlockStore.init(allocator);
    defer store.deinit();

    // Create orphan block
    var header = primitives.BlockHeader.init();
    header.number = 5;
    header.parent_hash = Hash.Hash{ 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99, 0x99 };

    const body = primitives.BlockBody.init();
    const block = try Block.from(&header, &body, allocator);

    try store.putBlock(block);

    const result = store.setCanonicalHead(block.hash);
    try std.testing.expectError(error.CannotSetOrphanAsHead, result);
}

test "BlockStore - sequential blocks build canonical chain" {
    const allocator = std.testing.allocator;
    var store = try BlockStore.init(allocator);
    defer store.deinit();

    // Create genesis
    const genesis = try Block.genesis(1, allocator);
    try store.putBlock(genesis);
    try store.setCanonicalHead(genesis.hash);

    // Create block 1 (parent = genesis)
    var header1 = primitives.BlockHeader.init();
    header1.number = 1;
    header1.parent_hash = genesis.hash;

    const body1 = primitives.BlockBody.init();
    const block1 = try Block.from(&header1, &body1, allocator);

    try store.putBlock(block1);
    try store.setCanonicalHead(block1.hash);

    try std.testing.expectEqual(@as(usize, 2), store.blockCount());
    try std.testing.expectEqual(@as(usize, 2), store.canonicalChainLength());
    try std.testing.expectEqual(@as(usize, 0), store.orphanCount());

    const head_number = store.getHeadBlockNumber();
    try std.testing.expect(head_number != null);
    try std.testing.expectEqual(@as(u64, 1), head_number.?);
}

test "BlockStore - orphan resolution when parent arrives" {
    const allocator = std.testing.allocator;
    var store = try BlockStore.init(allocator);
    defer store.deinit();

    // Create genesis
    const genesis = try Block.genesis(1, allocator);
    try store.putBlock(genesis);

    // Create block 1 first (will be parent)
    var header1 = primitives.BlockHeader.init();
    header1.number = 1;
    header1.parent_hash = genesis.hash;

    const body1 = primitives.BlockBody.init();
    const block1 = try Block.from(&header1, &body1, allocator);

    // Create block 2 with correct parent (but add before block 1 exists)
    var header2 = primitives.BlockHeader.init();
    header2.number = 2;
    header2.parent_hash = block1.hash;

    const body2 = primitives.BlockBody.init();
    const block2 = try Block.from(&header2, &body2, allocator);
    const block2_hash = block2.hash;

    // Add block2 first (should be orphan since parent doesn't exist)
    try store.putBlock(block2);

    // Should be orphan
    try std.testing.expectEqual(@as(usize, 2), store.blockCount()); // genesis + block2
    try std.testing.expectEqual(@as(usize, 1), store.orphanCount());
    try std.testing.expect(store.isOrphan(block2_hash));

    // Now add block 1 (parent)
    try store.putBlock(block1);

    // Orphan should be resolved
    try std.testing.expectEqual(@as(usize, 3), store.blockCount()); // genesis + block1 + block2
    try std.testing.expect(!store.isOrphan(block2_hash));
}

test "BlockStore - transitive orphan resolution resolves grandchildren" {
    const allocator = std.testing.allocator;
    var store = try BlockStore.init(allocator);
    defer store.deinit();

    const genesis = try Block.genesis(1, allocator);
    try store.putBlock(genesis);

    const body = primitives.BlockBody.init();
    var h1 = primitives.BlockHeader.init();
    h1.number = 1;
    h1.parent_hash = genesis.hash;
    const b1 = try Block.from(&h1, &body, allocator);

    var h2 = primitives.BlockHeader.init();
    h2.number = 2;
    h2.parent_hash = b1.hash;
    const b2 = try Block.from(&h2, &body, allocator);

    var h3 = primitives.BlockHeader.init();
    h3.number = 3;
    h3.parent_hash = b2.hash;
    const b3 = try Block.from(&h3, &body, allocator);

    // Insert grandchild and child before parent b1 arrives.
    try store.putBlock(b3);
    try store.putBlock(b2);
    try std.testing.expectEqual(@as(usize, 2), store.orphanCount());
    try std.testing.expect(store.isOrphan(b2.hash));
    try std.testing.expect(store.isOrphan(b3.hash));

    // Inserting b1 must transitively resolve both b2 and b3.
    try store.putBlock(b1);
    try std.testing.expectEqual(@as(usize, 0), store.orphanCount());
    try std.testing.expect(!store.isOrphan(b2.hash));
    try std.testing.expect(!store.isOrphan(b3.hash));
}

test "BlockStore - reorg to shorter fork prunes stale canonical heights" {
    const allocator = std.testing.allocator;
    var store = try BlockStore.init(allocator);
    defer store.deinit();

    const genesis = try Block.genesis(1, allocator);
    try store.putBlock(genesis);
    const body = primitives.BlockBody.init();

    // Fork A: 0 -> 1A -> 2A -> 3A
    var h1a = primitives.BlockHeader.init();
    h1a.number = 1;
    h1a.parent_hash = genesis.hash;
    h1a.timestamp = 100;
    const b1a = try Block.from(&h1a, &body, allocator);

    var h2a = primitives.BlockHeader.init();
    h2a.number = 2;
    h2a.parent_hash = b1a.hash;
    h2a.timestamp = 112;
    const b2a = try Block.from(&h2a, &body, allocator);

    var h3a = primitives.BlockHeader.init();
    h3a.number = 3;
    h3a.parent_hash = b2a.hash;
    h3a.timestamp = 124;
    const b3a = try Block.from(&h3a, &body, allocator);

    try store.putBlock(b1a);
    try store.putBlock(b2a);
    try store.putBlock(b3a);
    try store.setCanonicalHead(b3a.hash);
    try std.testing.expectEqual(@as(?u64, 3), store.getHeadBlockNumber());
    try std.testing.expectEqual(@as(usize, 4), store.canonicalChainLength());

    // Fork B (shorter): 0 -> 1B -> 2B
    var h1b = primitives.BlockHeader.init();
    h1b.number = 1;
    h1b.parent_hash = genesis.hash;
    h1b.timestamp = 200;
    const b1b = try Block.from(&h1b, &body, allocator);

    var h2b = primitives.BlockHeader.init();
    h2b.number = 2;
    h2b.parent_hash = b1b.hash;
    h2b.timestamp = 212;
    const b2b = try Block.from(&h2b, &body, allocator);

    try store.putBlock(b1b);
    try store.putBlock(b2b);
    try store.setCanonicalHead(b2b.hash);

    try std.testing.expectEqual(@as(?u64, 2), store.getHeadBlockNumber());
    try std.testing.expectEqual(@as(usize, 3), store.canonicalChainLength());
    try std.testing.expect(store.getBlockByNumber(3) == null);
    try std.testing.expectEqualSlices(u8, &b2b.hash, &store.getBlockByNumber(2).?.hash);
}

test "BlockStore - canonical head cache follows external index changes" {
    var store = try BlockStore.init(std.testing.allocator);
    defer store.deinit();
    const hash: Hash.Hash = @splat(0x42);
    try store.canonical_chain.put(0, hash);
    try std.testing.expectEqual(@as(?u64, 0), store.getHeadBlockNumber());
    try store.canonical_chain.put(1, hash);
    try std.testing.expectEqual(@as(?u64, 1), store.getHeadBlockNumber());
    try std.testing.expect(store.canonical_chain.remove(1));
    try std.testing.expectEqual(@as(?u64, 0), store.getHeadBlockNumber());
    try std.testing.expect(store.canonical_chain.remove(0));
    try std.testing.expectEqual(@as(?u64, null), store.getHeadBlockNumber());
}

test "BlockStore - equal-size canonical index changes affect head reads and pruning" {
    const allocator = std.testing.allocator;
    var store = try BlockStore.init(allocator);
    defer store.deinit();
    const genesis = try Block.genesis(1, allocator);
    try store.putBlock(genesis);
    const body = primitives.BlockBody.init();
    var header = primitives.BlockHeader.init();
    header.number = 1;
    header.parent_hash = genesis.hash;
    const first = try Block.from(&header, &body, allocator);
    try store.putBlock(first);
    header.number = 2;
    header.parent_hash = first.hash;
    const second = try Block.from(&header, &body, allocator);
    try store.putBlock(second);

    // Exercise both an explicit read and a reorg with no intervening read.
    for ([_]bool{ true, false }) |read_first| {
        try store.setCanonicalHead(genesis.hash);
        try store.setCanonicalHead(first.hash);
        try std.testing.expectEqual(@as(?u64, 1), store.getHeadBlockNumber());
        try std.testing.expect(store.canonical_chain.remove(0));
        try store.canonical_chain.put(2, second.hash);
        if (read_first) try std.testing.expectEqual(@as(?u64, 2), store.getHeadBlockNumber());
        try store.setCanonicalHead(first.hash);
        try std.testing.expectEqual(@as(?u64, 1), store.getHeadBlockNumber());
        try std.testing.expect(store.getCanonicalHash(2) == null);
    }
}
