//! ForkBlockCache - Remote block fetching with caching and async request/continue
//!
//! Fetches blocks from remote RPC provider with local caching:
//! - Async request queue for WASM-friendly RPC bridging
//! - Simple FIFO cache (10k blocks)
//! - Fork boundary checking (blocks <= forkBlock from remote)
//!
//! ## Architecture
//! - cache: Map<Hash, Block> - Recently fetched blocks
//! - cache_by_number: Map<u64, Hash> - Number -> hash lookup
//! - cache_queue: FIFO for eviction
//! - pending_queue/pending_by_id: Async RPC queue
//! - missing_numbers/missing_hashes: Negative cache

const std = @import("std");
const primitives = @import("primitives");
const Block = primitives.Block;
const BlockBody = primitives.BlockBody;
const BlockHeader = primitives.BlockHeader;
const Address = primitives.Address;
const Hash = primitives.Hash;
const Hex = primitives.Hex;
const Rlp = primitives.Rlp;
const json = std.json;

/// Max cache size (10k blocks)
const MAX_CACHE_SIZE: usize = 10_000;

/// Async RPC request kind
const RequestKind = enum {
    by_number,
    by_hash,
};

/// Pending request key for de-duplication
const PendingKey = struct {
    kind: RequestKind,
    number: u64,
    hash: Hash.Hash,
};

/// Pending request payload
pub const PendingRequest = struct {
    id: u64,
    kind: RequestKind,
    number: u64,
    hash: Hash.Hash,
    params_json: []u8,
};

/// ForkBlockCache - Remote block fetching with local cache
pub const ForkBlockCache = struct {
    allocator: std.mem.Allocator,

    /// Fork block number (blocks <= this are read-only from remote)
    fork_block_number: u64,

    /// Block cache (hash -> block)
    cache: std.AutoHashMap(Hash.Hash, Block.Block),

    /// Number -> hash lookup
    cache_by_number: std.AutoHashMap(u64, Hash.Hash),

    /// Cache FIFO queue (for eviction)
    cache_queue: std.ArrayList(Hash.Hash),

    /// Async request management
    pending_queue: std.ArrayList(u64),
    pending_by_id: std.AutoHashMap(u64, PendingRequest),
    pending_keys: std.AutoHashMap(PendingKey, u64),
    missing_numbers: std.AutoHashMap(u64, void),
    missing_hashes: std.AutoHashMap(Hash.Hash, void),
    next_request_id: u64,

    pub fn init(allocator: std.mem.Allocator, fork_block_number: u64) !ForkBlockCache {
        return .{
            .allocator = allocator,
            .fork_block_number = fork_block_number,
            .cache = std.AutoHashMap(Hash.Hash, Block.Block).init(allocator),
            .cache_by_number = std.AutoHashMap(u64, Hash.Hash).init(allocator),
            .cache_queue = .empty,
            .pending_queue = .empty,
            .pending_by_id = std.AutoHashMap(u64, PendingRequest).init(allocator),
            .pending_keys = std.AutoHashMap(PendingKey, u64).init(allocator),
            .missing_numbers = std.AutoHashMap(u64, void).init(allocator),
            .missing_hashes = std.AutoHashMap(Hash.Hash, void).init(allocator),
            .next_request_id = 1,
        };
    }

    pub fn deinit(self: *ForkBlockCache) void {
        var cache_it = self.cache.valueIterator();
        while (cache_it.next()) |block| {
            self.freeBlock(block);
        }
        self.cache.deinit();
        self.cache_by_number.deinit();
        self.cache_queue.deinit(self.allocator);

        var pending_it = self.pending_by_id.valueIterator();
        while (pending_it.next()) |req| {
            self.allocator.free(req.params_json);
        }
        self.pending_by_id.deinit();
        self.pending_queue.deinit(self.allocator);
        self.pending_keys.deinit();
        self.missing_numbers.deinit();
        self.missing_hashes.deinit();
    }

    /// Check if block number is within fork boundary
    pub fn isForkBlock(self: *ForkBlockCache, number: u64) bool {
        return number <= self.fork_block_number;
    }

    /// Get block by number (cache -> async RPC)
    pub fn getBlockByNumber(self: *ForkBlockCache, number: u64) !?Block.Block {
        if (!self.isForkBlock(number)) {
            return null; // Beyond fork
        }

        if (self.missing_numbers.contains(number)) {
            return null;
        }

        if (self.cache_by_number.get(number)) |hash| {
            if (self.cache.get(hash)) |block| {
                return block;
            }
            _ = self.cache_by_number.remove(number);
        }

        try self.queueRequest(.by_number, number, Hash.ZERO);
        return error.RpcPending;
    }

    /// Get block by hash (cache -> async RPC)
    pub fn getBlockByHash(self: *ForkBlockCache, hash: Hash.Hash) !?Block.Block {
        if (self.cache.get(hash)) |block| {
            return block;
        }

        if (self.missing_hashes.contains(hash)) {
            return null;
        }

        try self.queueRequest(.by_hash, 0, hash);
        return error.RpcPending;
    }

    /// Peek next pending request
    pub fn peekNextRequest(self: *ForkBlockCache) ?PendingRequest {
        if (self.pending_queue.items.len == 0) return null;
        const request_id = self.pending_queue.items[0];
        return self.pending_by_id.get(request_id);
    }

    /// Dequeue next pending request
    pub fn nextRequest(self: *ForkBlockCache) ?PendingRequest {
        if (self.pending_queue.items.len == 0) return null;
        const request_id = self.pending_queue.items[0];
        _ = self.pending_queue.orderedRemove(0);
        return self.pending_by_id.get(request_id);
    }

    /// Continue an async request with JSON response bytes.
    pub fn continueRequest(self: *ForkBlockCache, request_id: u64, response: []const u8) !void {
        const request = self.pending_by_id.get(request_id) orelse return error.InvalidRequest;
        defer {
            _ = self.pending_by_id.remove(request_id);
            _ = self.pending_keys.remove(PendingKey{
                .kind = request.kind,
                .number = request.number,
                .hash = request.hash,
            });
            self.allocator.free(request.params_json);
        }

        try self.handleBlockResponse(request, response);
    }

    fn queueRequest(self: *ForkBlockCache, kind: RequestKind, number: u64, hash: Hash.Hash) !void {
        const key = PendingKey{
            .kind = kind,
            .number = number,
            .hash = hash,
        };
        if (self.pending_keys.contains(key)) return;

        // Reserve the map slot first so params_json is never orphaned by a failed put.
        try self.pending_by_id.ensureUnusedCapacity(1);
        const params_json = try self.buildParamsJson(kind, number, hash);
        const request_id = self.next_request_id;
        self.next_request_id += 1;

        self.pending_by_id.putAssumeCapacity(request_id, .{
            .id = request_id,
            .kind = kind,
            .number = number,
            .hash = hash,
            .params_json = params_json,
        });
        try self.pending_queue.append(self.allocator, request_id);
        try self.pending_keys.put(key, request_id);
    }

    fn buildParamsJson(self: *ForkBlockCache, kind: RequestKind, number: u64, hash: Hash.Hash) ![]u8 {
        switch (kind) {
            .by_number => {
                return std.fmt.allocPrint(self.allocator, "[\"0x{x}\",false]", .{number});
            },
            .by_hash => {
                const hash_hex = try Hash.toHex(&hash, self.allocator);
                defer self.allocator.free(hash_hex);
                return std.fmt.allocPrint(self.allocator, "[\"{s}\",false]", .{hash_hex});
            },
        }
    }

    fn parseCoreHeaderFields(obj: json.ObjectMap, header: *BlockHeader.BlockHeader) !void {
        if (getString(obj, "parentHash")) |s| header.parent_hash = parseHexFixed(32, s) catch return error.InvalidResponse;
        if (getString(obj, "sha3Uncles") orelse getString(obj, "ommersHash")) |s| {
            header.ommers_hash = parseHexFixed(32, s) catch return error.InvalidResponse;
        }
        if (getString(obj, "miner") orelse getString(obj, "beneficiary")) |s| {
            header.beneficiary = Address.fromHex(s) catch return error.InvalidResponse;
        }
        if (getString(obj, "stateRoot")) |s| header.state_root = parseHexFixed(32, s) catch return error.InvalidResponse;
        if (getString(obj, "transactionsRoot")) |s| header.transactions_root = parseHexFixed(32, s) catch return error.InvalidResponse;
        if (getString(obj, "receiptsRoot")) |s| header.receipts_root = parseHexFixed(32, s) catch return error.InvalidResponse;
        if (getString(obj, "logsBloom")) |s| header.logs_bloom = parseHexFixed(256, s) catch return error.InvalidResponse;
        if (getString(obj, "difficulty")) |s| header.difficulty = parseHexU256(s) catch return error.InvalidResponse;
        if (getString(obj, "gasLimit")) |s| header.gas_limit = parseHexU64(s) catch return error.InvalidResponse;
        if (getString(obj, "gasUsed")) |s| header.gas_used = parseHexU64(s) catch return error.InvalidResponse;
        if (getString(obj, "timestamp")) |s| header.timestamp = parseHexU64(s) catch return error.InvalidResponse;
        if (getString(obj, "mixHash")) |s| header.mix_hash = parseHexFixed(32, s) catch return error.InvalidResponse;
        if (getString(obj, "nonce")) |s| {
            const nonce = parseHexU64(s) catch return error.InvalidResponse;
            std.mem.writeInt(u64, header.nonce[0..], nonce, .big);
        }
    }

    fn parsePostMergeHeaderFields(obj: json.ObjectMap, header: *BlockHeader.BlockHeader) !void {
        if (getString(obj, "baseFeePerGas")) |s| header.base_fee_per_gas = parseHexU256(s) catch return error.InvalidResponse;
        if (getString(obj, "withdrawalsRoot")) |s| header.withdrawals_root = parseHexFixed(32, s) catch return error.InvalidResponse;
        if (getString(obj, "blobGasUsed")) |s| header.blob_gas_used = parseHexU64(s) catch return error.InvalidResponse;
        if (getString(obj, "excessBlobGas")) |s| header.excess_blob_gas = parseHexU64(s) catch return error.InvalidResponse;
        if (getString(obj, "parentBeaconBlockRoot")) |s| header.parent_beacon_block_root = parseHexFixed(32, s) catch return error.InvalidResponse;
        if (getString(obj, "requestsHash")) |s| header.requests_hash = parseHexFixed(32, s) catch return error.InvalidResponse;
        if (getString(obj, "blockAccessListHash")) |s| header.block_access_list_hash = parseHexFixed(32, s) catch return error.InvalidResponse;
    }

    fn handleBlockResponse(self: *ForkBlockCache, request: PendingRequest, response: []const u8) !void {
        const parsed = try json.parseFromSlice(json.Value, self.allocator, response, .{});
        defer parsed.deinit();

        if (parsed.value == .null) {
            try self.markMissing(request);
            return;
        }
        if (parsed.value != .object) return error.InvalidResponse;
        const obj = parsed.value.object;

        const hash_hex = getString(obj, "hash") orelse return error.InvalidResponse;
        const hash = parseHexFixed(32, hash_hex) catch return error.InvalidResponse;
        if (request.kind == .by_hash and !std.mem.eql(u8, &hash, &request.hash)) {
            return error.InvalidResponse;
        }

        var header = BlockHeader.init();
        if (getString(obj, "number")) |num_str| {
            const parsed_num = parseHexU64(num_str) catch return error.InvalidResponse;
            if (request.kind == .by_number and parsed_num != request.number) return error.InvalidResponse;
            header.number = parsed_num;
        } else if (request.kind == .by_number) {
            header.number = request.number;
        }

        try parseCoreHeaderFields(obj, &header);
        try parsePostMergeHeaderFields(obj, &header);

        const size = if (getString(obj, "size")) |s| parseHexU64(s) catch return error.InvalidResponse else 0;
        const total_difficulty: ?u256 = if (getString(obj, "totalDifficulty")) |s|
            parseHexU256(s) catch return error.InvalidResponse
        else
            null;

        if (!self.isForkBlock(header.number)) {
            try self.markMissing(request);
            return;
        }

        // Allocate extra_data last: putCache takes ownership on every path.
        if (getString(obj, "extraData")) |extra_str| {
            if (extra_str.len > 2) {
                header.extra_data = Hex.hexToBytes(self.allocator, extra_str) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => return error.InvalidResponse,
                };
            }
        }

        var body = BlockBody.init();
        {
            errdefer if (header.extra_data.len != 0) self.allocator.free(header.extra_data);
            body.withdrawals = try self.parseWithdrawals(obj);
        }

        const block = Block.Block{
            .header = header,
            .body = body,
            .hash = hash,
            .size = size,
            .total_difficulty = total_difficulty,
        };
        try self.putCache(request.kind, block);
    }

    /// Providers return an EIP-4895 array. Typed RpcClient blocks carry its RLP encoding.
    fn parseWithdrawals(self: *ForkBlockCache, obj: json.ObjectMap) !?[]const BlockBody.Withdrawal {
        const value = obj.get("withdrawals") orelse return null;
        if (value == .null) return null;
        if (value == .string) {
            if (std.mem.eql(u8, value.string, "0x")) return null;
            return try self.decodeWithdrawals(value.string);
        }
        if (value != .array) return error.InvalidResponse;

        const items = value.array.items;
        const withdrawals = try self.allocator.alloc(BlockBody.Withdrawal, items.len);
        errdefer self.allocator.free(withdrawals);
        for (items, withdrawals) |item, *withdrawal| {
            if (item != .object) return error.InvalidResponse;
            const address = getString(item.object, "address") orelse return error.InvalidResponse;
            withdrawal.* = .{
                .index = try requireU64(item.object, "index"),
                .validator_index = try requireU64(item.object, "validatorIndex"),
                .address = Address.fromHex(address) catch return error.InvalidResponse,
                .amount = try requireU64(item.object, "amount"),
            };
        }
        return withdrawals;
    }

    fn decodeWithdrawals(self: *ForkBlockCache, hex: []const u8) ![]const BlockBody.Withdrawal {
        const bytes = Hex.hexToBytes(self.allocator, hex) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.InvalidResponse,
        };
        defer self.allocator.free(bytes);
        const decoded = Rlp.decode(self.allocator, bytes, false) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.InvalidResponse,
        };
        defer decoded.data.deinit(self.allocator);
        if (decoded.data != .List) return error.InvalidResponse;

        const items = decoded.data.List;
        const withdrawals = try self.allocator.alloc(BlockBody.Withdrawal, items.len);
        errdefer self.allocator.free(withdrawals);
        for (items, withdrawals) |item, *withdrawal| {
            if (item != .List or item.List.len != 4) return error.InvalidResponse;
            const fields = item.List;
            if (fields[2] != .String or fields[2].String.len != 20) return error.InvalidResponse;
            withdrawal.* = .{
                .index = try withdrawalU64(fields[0]),
                .validator_index = try withdrawalU64(fields[1]),
                .address = .{ .bytes = fields[2].String[0..20].* },
                .amount = try withdrawalU64(fields[3]),
            };
        }
        return withdrawals;
    }

    fn withdrawalU64(field: Rlp.Data) !u64 {
        if (field != .String or field.String.len > 8) return error.InvalidResponse;
        // Canonical RLP integers use the empty string for zero and no leading zeroes.
        if (field.String.len != 0 and field.String[0] == 0) return error.InvalidResponse;
        var value: u64 = 0;
        for (field.String) |byte| value = (value << 8) | byte;
        return value;
    }

    fn markMissing(self: *ForkBlockCache, request: PendingRequest) !void {
        switch (request.kind) {
            .by_number => try self.missing_numbers.put(request.number, {}),
            .by_hash => try self.missing_hashes.put(request.hash, {}),
        }
    }

    /// Put block in cache (with FIFO eviction). Takes ownership of `block`:
    /// it is freed if already cached or if storing it fails.
    fn putCache(self: *ForkBlockCache, kind: RequestKind, block: Block.Block) !void {
        const block_hash = block.hash;
        const block_number = block.header.number;

        if (self.cache.contains(block_hash)) {
            self.freeBlock(&block);
            if (kind == .by_number) try self.cache_by_number.put(block_number, block_hash);
            return;
        }

        {
            errdefer self.freeBlock(&block);
            if (self.cache.count() >= MAX_CACHE_SIZE) {
                try self.evictOldest();
            }
            try self.cache.put(block_hash, block);
        }
        try self.cache_queue.append(self.allocator, block_hash);
        // A block fetched by hash can be a side block, so only a by-number
        // response says which hash is canonical at this height.
        if (kind == .by_number) try self.cache_by_number.put(block_number, block_hash);
    }

    /// Evict oldest block from cache (FIFO)
    fn evictOldest(self: *ForkBlockCache) !void {
        if (self.cache_queue.items.len == 0) return;

        const oldest_hash = self.cache_queue.orderedRemove(0);
        if (self.cache.fetchRemove(oldest_hash)) |entry| {
            self.freeBlock(&entry.value);
            const number = entry.value.header.number;
            if (self.cache_by_number.get(number)) |hash| {
                if (std.mem.eql(u8, &hash, &oldest_hash)) _ = self.cache_by_number.remove(number);
            }
        }
    }

    fn freeBlock(self: *ForkBlockCache, block: *const Block.Block) void {
        if (block.header.extra_data.len != 0) {
            self.allocator.free(block.header.extra_data);
        }
        if (block.body.withdrawals) |withdrawals| self.allocator.free(withdrawals);
    }

    /// Get cache size
    pub fn cacheSize(self: *ForkBlockCache) usize {
        return self.cache.count();
    }

    /// Check if block is cached
    pub fn isCached(self: *ForkBlockCache, hash: Hash.Hash) bool {
        return self.cache.contains(hash);
    }
};

fn getString(obj: json.ObjectMap, key: []const u8) ?[]const u8 {
    if (obj.get(key)) |value| {
        if (value == .string) return value.string;
    }
    return null;
}

fn requireU64(obj: json.ObjectMap, key: []const u8) error{InvalidResponse}!u64 {
    const hex = getString(obj, key) orelse return error.InvalidResponse;
    return parseHexU64(hex) catch error.InvalidResponse;
}

fn parseHexU64(hex: []const u8) !u64 {
    if (hex.len == 0) return 0;
    const stripped = if (std.mem.startsWith(u8, hex, "0x")) hex[2..] else hex;
    if (stripped.len == 0) return 0;
    return std.fmt.parseInt(u64, stripped, 16);
}

fn parseHexU256(hex: []const u8) !u256 {
    if (hex.len == 0) return 0;
    const stripped = if (std.mem.startsWith(u8, hex, "0x")) hex[2..] else hex;
    if (stripped.len == 0) return 0;
    var result: u256 = 0;
    for (stripped) |c| {
        const digit: u256 = switch (c) {
            '0'...'9' => c - '0',
            'a'...'f' => c - 'a' + 10,
            'A'...'F' => c - 'A' + 10,
            else => return error.InvalidHex,
        };
        const shifted = std.math.mul(u256, result, 16) catch return error.Overflow;
        result = std.math.add(u256, shifted, digit) catch return error.Overflow;
    }
    return result;
}

fn parseHexFixed(comptime N: usize, hex: []const u8) ![N]u8 {
    if (!std.mem.startsWith(u8, hex, "0x")) return error.InvalidHex;
    return Hex.hexToBytesFixed(N, hex);
}

// ============================================================================
// Tests
// ============================================================================

test "ForkBlockCache - init and deinit" {
    const allocator = std.testing.allocator;
    var cache = try ForkBlockCache.init(allocator, 1000);
    defer cache.deinit();

    try std.testing.expectEqual(@as(usize, 0), cache.cacheSize());
}

test "ForkBlockCache - isForkBlock boundary check" {
    const allocator = std.testing.allocator;
    var cache = try ForkBlockCache.init(allocator, 1000);
    defer cache.deinit();

    try std.testing.expect(cache.isForkBlock(500));
    try std.testing.expect(cache.isForkBlock(1000));
    try std.testing.expect(!cache.isForkBlock(1001));
}

test "ForkBlockCache - fetch by number queues request" {
    const allocator = std.testing.allocator;
    var cache = try ForkBlockCache.init(allocator, 1000);
    defer cache.deinit();

    try std.testing.expectError(error.RpcPending, cache.getBlockByNumber(5));
    const request = cache.peekNextRequest() orelse {
        try std.testing.expect(false);
        return;
    };
    try std.testing.expectEqual(@as(u64, 5), request.number);
}

test "ForkBlockCache - continue caches block" {
    const allocator = std.testing.allocator;
    var cache = try ForkBlockCache.init(allocator, 1000);
    defer cache.deinit();

    try std.testing.expectError(error.RpcPending, cache.getBlockByNumber(7));
    const request = cache.nextRequest() orelse {
        try std.testing.expect(false);
        return;
    };

    const hash_hex = "0x" ++ (@as(*const [(32) * 2]u8, @ptrCast(&@as([32][2]u8, @splat("11".*)))));
    const response = try std.fmt.allocPrint(allocator, "{{\"hash\":\"{s}\",\"number\":\"0x7\"}}", .{hash_hex});
    defer allocator.free(response);

    try cache.continueRequest(request.id, response);

    const block = try cache.getBlockByNumber(7);
    try std.testing.expect(block != null);
    try std.testing.expectEqual(@as(u64, 7), block.?.header.number);
}

test "ForkBlockCache - preserves Prague and Amsterdam header commitments" {
    var cache = try ForkBlockCache.init(std.testing.allocator, 1000);
    defer cache.deinit();

    try std.testing.expectError(error.RpcPending, cache.getBlockByNumber(7));
    const request = cache.nextRequest() orelse return error.TestUnexpectedResult;

    const response = "{\"hash\":\"0x" ++ (@as(*const [(32) * 2]u8, @ptrCast(&@as([32][2]u8, @splat("11".*))))) ++
        "\",\"requestsHash\":\"0x" ++ (@as(*const [(32) * 2]u8, @ptrCast(&@as([32][2]u8, @splat("22".*))))) ++
        "\",\"blockAccessListHash\":\"0x" ++ (@as(*const [(32) * 2]u8, @ptrCast(&@as([32][2]u8, @splat("33".*))))) ++ "\"}";
    try cache.continueRequest(request.id, response);

    const block = (try cache.getBlockByNumber(7)) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(?Hash.Hash, @as(Hash.Hash, @splat(0x22))), block.header.requests_hash);
    try std.testing.expectEqual(@as(?Hash.Hash, @as(Hash.Hash, @splat(0x33))), block.header.block_access_list_hash);
}

test "ForkBlockCache - keeps withdrawals and rejects malformed ones" {
    var cache = try ForkBlockCache.init(std.testing.allocator, 1000);
    defer cache.deinit();

    try std.testing.expectError(error.RpcPending, cache.getBlockByNumber(7));
    const malformed = cache.nextRequest() orelse return error.TestUnexpectedResult;
    try std.testing.expectError(error.InvalidResponse, cache.continueRequest(malformed.id,
        \\{"hash":"0x1111111111111111111111111111111111111111111111111111111111111111","extraData":"0x0102","withdrawals":[{"index":"0x1"}]}
    ));

    try std.testing.expectError(error.RpcPending, cache.getBlockByNumber(7));
    const request = cache.nextRequest() orelse return error.TestUnexpectedResult;
    try cache.continueRequest(request.id,
        \\{"hash":"0x1111111111111111111111111111111111111111111111111111111111111111","withdrawals":[{"index":"0x1","validatorIndex":"0x2","address":"0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","amount":"0x7f"}]}
    );

    const block = (try cache.getBlockByNumber(7)) orelse return error.TestUnexpectedResult;
    const withdrawals = block.body.withdrawals orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(usize, 1), withdrawals.len);
    try std.testing.expectEqual(BlockBody.Withdrawal{
        .index = 1,
        .validator_index = 2,
        .address = try Address.fromHex("0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
        .amount = 0x7f,
    }, withdrawals[0]);
}

test "ForkBlockCache - side block fetched by hash does not replace the canonical number" {
    var cache = try ForkBlockCache.init(std.testing.allocator, 1000);
    defer cache.deinit();
    const canonical: Hash.Hash = @splat(0x11);
    const side: Hash.Hash = @splat(0x22);
    const canonical_response =
        \\{"hash":"0x1111111111111111111111111111111111111111111111111111111111111111","number":"0x7"}
    ;
    const side_response =
        \\{"hash":"0x2222222222222222222222222222222222222222222222222222222222222222","number":"0x7"}
    ;

    // The side block arrives first: it must not answer the by-number lookup.
    try std.testing.expectError(error.RpcPending, cache.getBlockByHash(side));
    try cache.continueRequest(cache.nextRequest().?.id, side_response);
    try std.testing.expectError(error.RpcPending, cache.getBlockByNumber(7));
    try cache.continueRequest(cache.nextRequest().?.id, canonical_response);
    try std.testing.expectEqual(canonical, (try cache.getBlockByNumber(7)).?.hash);
    try std.testing.expectEqual(side, (try cache.getBlockByHash(side)).?.hash);
}

test "ForkBlockCache - by-number lookup resolves to a block already cached by hash" {
    var cache = try ForkBlockCache.init(std.testing.allocator, 1000);
    defer cache.deinit();
    const hash: Hash.Hash = @splat(0x11);
    const response =
        \\{"hash":"0x1111111111111111111111111111111111111111111111111111111111111111","number":"0x7"}
    ;

    try std.testing.expectError(error.RpcPending, cache.getBlockByHash(hash));
    try cache.continueRequest(cache.nextRequest().?.id, response);
    try std.testing.expectError(error.RpcPending, cache.getBlockByNumber(7));
    try cache.continueRequest(cache.nextRequest().?.id, response);
    try std.testing.expectEqual(hash, (try cache.getBlockByNumber(7)).?.hash);
    try std.testing.expectEqual(@as(usize, 1), cache.cacheSize());
}

const test_hash_11 = "0x" ++ (@as(*const [(32) * 2]u8, @ptrCast(&@as([32][2]u8, @splat("11".*)))));

test "ForkBlockCache - beyond-fork response frees extraData" {
    var cache = try ForkBlockCache.init(std.testing.allocator, 1000);
    defer cache.deinit();

    const hash: Hash.Hash = @splat(0x11);
    try std.testing.expectError(error.RpcPending, cache.getBlockByHash(hash));
    const request = cache.nextRequest() orelse return error.TestUnexpectedResult;

    const response = "{\"hash\":\"" ++ test_hash_11 ++ "\",\"number\":\"0x7d1\",\"extraData\":\"0xabcd\"}";
    try cache.continueRequest(request.id, response);

    try std.testing.expect(!cache.isCached(hash));
    try std.testing.expect((try cache.getBlockByHash(hash)) == null);
}

/// Queues the same block by number and by hash, then answers both with the
/// same hash and an allocated extraData, so the second response is a duplicate.
fn forkCacheDuplicateResponses(allocator: std.mem.Allocator) !void {
    var cache = try ForkBlockCache.init(allocator, 1000);
    defer cache.deinit();

    const hash: Hash.Hash = @splat(0x11);
    if (cache.getBlockByNumber(7)) |_| return error.TestUnexpectedResult else |err| if (err != error.RpcPending) return err;
    if (cache.getBlockByHash(hash)) |_| return error.TestUnexpectedResult else |err| if (err != error.RpcPending) return err;
    const by_number = cache.nextRequest() orelse return error.TestUnexpectedResult;
    const by_hash = cache.nextRequest() orelse return error.TestUnexpectedResult;

    const response = "{\"hash\":\"" ++ test_hash_11 ++ "\",\"number\":\"0x7\",\"extraData\":\"0xabcd\"," ++
        "\"withdrawals\":[{\"index\":\"0x1\",\"validatorIndex\":\"0x2\",\"address\":\"0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\",\"amount\":\"0x7f\"}]}";
    try cache.continueRequest(by_number.id, response);
    const typed_response = "{\"hash\":\"" ++ test_hash_11 ++ "\",\"number\":\"0x7\",\"extraData\":\"0xabcd\"," ++
        "\"withdrawals\":\"0xd9d8010294aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa7f\"}";
    try cache.continueRequest(by_hash.id, typed_response);

    try std.testing.expectEqual(@as(usize, 1), cache.cacheSize());
    const block = (try cache.getBlockByHash(hash)) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualSlices(u8, &.{ 0xab, 0xcd }, block.header.extra_data);
}

test "ForkBlockCache - duplicate hash response frees extraData and withdrawals" {
    try forkCacheDuplicateResponses(std.testing.allocator);
}

test "ForkBlockCache - request and response paths free every allocation on OutOfMemory" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, forkCacheDuplicateResponses, .{});
}

test "ForkBlockCache - parseHexU256 rejects >64 hex digit overflow" {
    const too_long = "0x10000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expectError(error.Overflow, parseHexU256(too_long));
    const max_u256_hex = "0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff";
    try std.testing.expectEqual(std.math.maxInt(u256), try parseHexU256(max_u256_hex));
}

test "ForkBlockCache - rejects malformed typed withdrawals without caching a block" {
    var cache = try ForkBlockCache.init(std.testing.allocator, 1000);
    defer cache.deinit();

    for ([_][]const u8{
        "false",
        "\"0xc\"",
        "\"0xgg\"",
        "\"0x80\"", // string instead of list
        "\"0xc000\"", // trailing bytes
        "\"0xc1c0\"", // missing fields
        "\"0xc5c40102807f\"", // address length
        "\"0xd9d8000294aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa7f\"", // non-canonical zero
        "\"0xd9d8c00294aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa7f\"", // list instead of index
        "\"0xe2e1890102030405060708090294aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa7f\"", // overflows u64
    }) |value| {
        try std.testing.expectError(error.RpcPending, cache.getBlockByNumber(7));
        const request = cache.nextRequest() orelse return error.TestUnexpectedResult;
        const response = try std.fmt.allocPrint(std.testing.allocator,
            \\{{"hash":"{s}","extraData":"0x0102","withdrawals":{s}}}
        , .{ test_hash_11, value });
        defer std.testing.allocator.free(response);
        try std.testing.expectError(error.InvalidResponse, cache.continueRequest(request.id, response));
        try std.testing.expectEqual(@as(usize, 0), cache.cacheSize());
    }
}
