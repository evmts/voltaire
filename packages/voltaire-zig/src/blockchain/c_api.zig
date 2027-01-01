//! Blockchain C API
//!
//! FFI exports for Blockchain and ForkBlockCache with async request/continue support.
//! Uses JSON serialization for block transfer.

const std = @import("std");
const primitives = @import("primitives");
const blockchain_mod = @import("blockchain");

const Blockchain = blockchain_mod.Blockchain;
const ForkBlockCache = blockchain_mod.ForkBlockCache;
const Block = primitives.Block;
const BlockBody = primitives.BlockBody;
const Hash = primitives.Hash;
const Hex = primitives.Hex;
const Address = primitives.Address;

// Provide a no-op entry to satisfy WASI libc linkage for reactor-style WASM builds.
pub fn main() callconv(.c) void {}

// ============================================================================
// Error Codes
// ============================================================================

pub const BLOCKCHAIN_SUCCESS: c_int = 0;
pub const BLOCKCHAIN_ERROR_INVALID_INPUT: c_int = -1;
pub const BLOCKCHAIN_ERROR_OUT_OF_MEMORY: c_int = -2;
pub const BLOCKCHAIN_ERROR_BLOCK_NOT_FOUND: c_int = -3;
pub const BLOCKCHAIN_ERROR_INVALID_PARENT: c_int = -4;
pub const BLOCKCHAIN_ERROR_ORPHAN_HEAD: c_int = -5;
pub const BLOCKCHAIN_ERROR_INVALID_HASH: c_int = -6;
pub const BLOCKCHAIN_ERROR_RPC_PENDING: c_int = -7;
pub const BLOCKCHAIN_ERROR_NO_PENDING_REQUEST: c_int = -8;
pub const BLOCKCHAIN_ERROR_OUTPUT_TOO_SMALL: c_int = -9;
pub const BLOCKCHAIN_ERROR_INVALID_REQUEST: c_int = -10;
pub const BLOCKCHAIN_ERROR_NOT_IMPLEMENTED: c_int = -999;

// ============================================================================
// Opaque Handle Types
// ============================================================================

pub const BlockchainHandle = *anyopaque;

// ============================================================================
// Global Allocator
// ============================================================================

// Statically initialized: a lazy check-then-set init races when two threads
// make their first C-API call concurrently and wipes live allocator state.
var gpa_instance: std.heap.DebugAllocator(.{}) = .{};

fn getAllocator() std.mem.Allocator {
    return gpa_instance.allocator();
}

// C callers may pass NULL. Handles are optional so the null checks are real:
// a non-optional `*anyopaque` parameter is marked nonnull and the optimizer
// may delete `@intFromPtr(handle) == 0` guards.
fn chainFrom(handle: ?BlockchainHandle) ?*Blockchain {
    return @ptrCast(@alignCast(handle orelse return null));
}

fn cacheFrom(handle: ?ForkBlockCacheHandle) ?*ForkBlockCache {
    return @ptrCast(@alignCast(handle orelse return null));
}

// ============================================================================
// Blockchain Lifecycle
// ============================================================================

/// Create Blockchain without fork cache
export fn blockchain_create() callconv(.c) ?BlockchainHandle {
    const allocator = getAllocator();
    const chain = allocator.create(Blockchain) catch return null;
    chain.* = Blockchain.init(allocator, null) catch {
        allocator.destroy(chain);
        return null;
    };
    return @ptrCast(chain);
}

/// Destroy Blockchain
export fn blockchain_destroy(handle: ?BlockchainHandle) callconv(.c) void {
    const chain = chainFrom(handle) orelse return;
    const allocator = getAllocator();
    chain.deinit();
    allocator.destroy(chain);
}

/// Get local block count
export fn blockchain_local_block_count(handle: ?BlockchainHandle) callconv(.c) usize {
    const chain = chainFrom(handle) orelse return 0;
    return chain.localBlockCount();
}

/// Get canonical chain length
export fn blockchain_canonical_chain_length(handle: ?BlockchainHandle) callconv(.c) usize {
    const chain = chainFrom(handle) orelse return 0;
    return chain.canonicalChainLength();
}

// ============================================================================
// Fork Block Cache Lifecycle
// ============================================================================

/// Opaque handle to ForkBlockCache
pub const ForkBlockCacheHandle = *anyopaque;

/// Create fork block cache (async request/continue)
export fn fork_block_cache_create(
    rpc_context: usize,
    vtable_fetch_by_number: usize,
    vtable_fetch_by_hash: usize,
    fork_block_number: u64,
) callconv(.c) ?ForkBlockCacheHandle {
    _ = rpc_context;
    _ = vtable_fetch_by_number;
    _ = vtable_fetch_by_hash;

    const allocator = getAllocator();
    const cache = allocator.create(ForkBlockCache) catch return null;
    cache.* = ForkBlockCache.init(allocator, fork_block_number) catch {
        allocator.destroy(cache);
        return null;
    };

    return @ptrCast(cache);
}

/// Destroy fork block cache
export fn fork_block_cache_destroy(handle: ?ForkBlockCacheHandle) callconv(.c) void {
    const cache = cacheFrom(handle) orelse return;
    const allocator = getAllocator();
    cache.deinit();
    allocator.destroy(cache);
}

/// Get next pending fork block request (method + params)
export fn fork_block_cache_next_request(
    handle: ?ForkBlockCacheHandle,
    out_request_id_ptr: ?*u64,
    out_method_ptr: ?[*]u8,
    method_buf_len: usize,
    out_method_len_ptr: ?*usize,
    out_params_ptr: ?[*]u8,
    params_buf_len: usize,
    out_params_len_ptr: ?*usize,
) callconv(.c) c_int {
    const cache = cacheFrom(handle) orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;
    const out_request_id = out_request_id_ptr orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;
    const out_method = out_method_ptr orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;
    const out_method_len = out_method_len_ptr orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;
    const out_params = out_params_ptr orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;
    const out_params_len = out_params_len_ptr orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;

    const request = cache.peekNextRequest() orelse return BLOCKCHAIN_ERROR_NO_PENDING_REQUEST;

    const method = switch (request.kind) {
        .by_number => "eth_getBlockByNumber",
        .by_hash => "eth_getBlockByHash",
    };

    out_method_len.* = method.len;
    out_params_len.* = request.params_json.len;

    if (method_buf_len < method.len) return BLOCKCHAIN_ERROR_OUTPUT_TOO_SMALL;
    if (params_buf_len < request.params_json.len) return BLOCKCHAIN_ERROR_OUTPUT_TOO_SMALL;

    _ = cache.nextRequest();

    @memcpy(out_method[0..method.len], method);
    @memcpy(out_params[0..request.params_json.len], request.params_json);
    out_request_id.* = request.id;

    return BLOCKCHAIN_SUCCESS;
}

/// Continue an async fork block request with JSON response bytes.
export fn fork_block_cache_continue(
    handle: ?ForkBlockCacheHandle,
    request_id: u64,
    response_ptr: ?[*]const u8,
    response_len: usize,
) callconv(.c) c_int {
    const cache = cacheFrom(handle) orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;
    const response_bytes = response_ptr orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;
    const response = response_bytes[0..response_len];
    cache.continueRequest(request_id, response) catch |err| {
        return switch (err) {
            error.InvalidRequest => BLOCKCHAIN_ERROR_INVALID_REQUEST,
            else => BLOCKCHAIN_ERROR_INVALID_INPUT,
        };
    };

    return BLOCKCHAIN_SUCCESS;
}

// ============================================================================
// Blockchain with Fork
// ============================================================================

/// Create Blockchain with fork cache
export fn blockchain_create_with_fork(
    fork_cache: ?ForkBlockCacheHandle,
) callconv(.c) ?BlockchainHandle {
    const cache = cacheFrom(fork_cache) orelse return null;
    const allocator = getAllocator();
    const chain = allocator.create(Blockchain) catch return null;

    chain.* = Blockchain.init(allocator, cache) catch {
        allocator.destroy(chain);
        return null;
    };
    return @ptrCast(chain);
}

// ============================================================================
// Block Operations
// ============================================================================

const MAX_BLOCK_JSON: usize = 4096;

/// Longest optional value: a quoted, 0x-prefixed 32-byte word.
const OPTIONAL_JSON_LEN: usize = 68;

fn optionalQuantityJson(buf: *[OPTIONAL_JSON_LEN]u8, value: anytype) ![]const u8 {
    const quantity = value orelse return "null";
    return std.fmt.bufPrint(buf, "\"0x{x}\"", .{quantity});
}

fn optionalHashJson(buf: *[OPTIONAL_JSON_LEN]u8, value: ?Hash.Hash) ![]const u8 {
    const hash = value orelse return "null";
    return std.fmt.bufPrint(buf, "\"0x{x}\"", .{&hash});
}

fn formatBlockJson(allocator: std.mem.Allocator, block: Block.Block) ![]u8 {
    const hash_hex = try Hex.toHex(allocator, block.hash[0..]);
    defer allocator.free(hash_hex);

    const parent_hex = try Hex.toHex(allocator, block.header.parent_hash[0..]);
    defer allocator.free(parent_hex);

    const ommers_hex = try Hex.toHex(allocator, block.header.ommers_hash[0..]);
    defer allocator.free(ommers_hex);

    const beneficiary_hex = Address.toHex(block.header.beneficiary);

    const state_root_hex = try Hex.toHex(allocator, block.header.state_root[0..]);
    defer allocator.free(state_root_hex);

    const tx_root_hex = try Hex.toHex(allocator, block.header.transactions_root[0..]);
    defer allocator.free(tx_root_hex);

    const receipts_root_hex = try Hex.toHex(allocator, block.header.receipts_root[0..]);
    defer allocator.free(receipts_root_hex);

    const logs_bloom_hex = try Hex.toHex(allocator, block.header.logs_bloom[0..]);
    defer allocator.free(logs_bloom_hex);

    const mix_hash_hex = try Hex.toHex(allocator, block.header.mix_hash[0..]);
    defer allocator.free(mix_hash_hex);

    const nonce_hex = try Hex.toHex(allocator, block.header.nonce[0..]);
    defer allocator.free(nonce_hex);

    var extra_data_hex: []const u8 = "0x";
    var extra_allocated = false;
    if (block.header.extra_data.len != 0) {
        extra_data_hex = try Hex.toHex(allocator, block.header.extra_data);
        extra_allocated = true;
    }
    defer if (extra_allocated) allocator.free(extra_data_hex);

    var difficulty_buf: [66]u8 = undefined;
    const difficulty_hex = try std.fmt.bufPrint(&difficulty_buf, "0x{x}", .{block.header.difficulty});

    var number_buf: [18]u8 = undefined;
    const number_hex = try std.fmt.bufPrint(&number_buf, "0x{x}", .{block.header.number});

    var gas_limit_buf: [18]u8 = undefined;
    const gas_limit_hex = try std.fmt.bufPrint(&gas_limit_buf, "0x{x}", .{block.header.gas_limit});

    var gas_used_buf: [18]u8 = undefined;
    const gas_used_hex = try std.fmt.bufPrint(&gas_used_buf, "0x{x}", .{block.header.gas_used});

    var timestamp_buf: [18]u8 = undefined;
    const timestamp_hex = try std.fmt.bufPrint(&timestamp_buf, "0x{x}", .{block.header.timestamp});

    var size_buf: [18]u8 = undefined;
    const size_hex = try std.fmt.bufPrint(&size_buf, "0x{x}", .{block.size});

    var base_fee_buf: [OPTIONAL_JSON_LEN]u8 = undefined;
    var withdrawals_root_buf: [OPTIONAL_JSON_LEN]u8 = undefined;
    var blob_gas_used_buf: [OPTIONAL_JSON_LEN]u8 = undefined;
    var excess_blob_gas_buf: [OPTIONAL_JSON_LEN]u8 = undefined;
    var beacon_root_buf: [OPTIONAL_JSON_LEN]u8 = undefined;
    var requests_hash_buf: [OPTIONAL_JSON_LEN]u8 = undefined;
    var access_list_hash_buf: [OPTIONAL_JSON_LEN]u8 = undefined;
    var total_diff_buf: [OPTIONAL_JSON_LEN]u8 = undefined;

    // Body fields are RLP lists; "0x" marks one the block does not carry. Fork
    // blocks are requested without full transactions or ommer headers.
    var withdrawals_hex: []const u8 = "0x";
    var withdrawals_allocated = false;
    if (block.body.withdrawals) |withdrawals| {
        const encoded = try BlockBody.rlpEncodeWithdrawals(withdrawals, allocator);
        defer allocator.free(encoded);
        withdrawals_hex = try Hex.toHex(allocator, encoded);
        withdrawals_allocated = true;
    }
    defer if (withdrawals_allocated) allocator.free(withdrawals_hex);

    return std.fmt.allocPrint(allocator,
        \\{{"hash":"{s}","parentHash":"{s}","ommersHash":"{s}","beneficiary":"{s}","stateRoot":"{s}","transactionsRoot":"{s}","receiptsRoot":"{s}","logsBloom":"{s}","difficulty":"{s}","number":"{s}","gasLimit":"{s}","gasUsed":"{s}","timestamp":"{s}","extraData":"{s}","mixHash":"{s}","nonce":"{s}","baseFeePerGas":{s},"withdrawalsRoot":{s},"blobGasUsed":{s},"excessBlobGas":{s},"parentBeaconBlockRoot":{s},"requestsHash":{s},"blockAccessListHash":{s},"transactions":"0x","ommers":"0x","withdrawals":"{s}","size":"{s}","totalDifficulty":{s}}}
    , .{
        hash_hex,
        parent_hex,
        ommers_hex,
        beneficiary_hex[0..],
        state_root_hex,
        tx_root_hex,
        receipts_root_hex,
        logs_bloom_hex,
        difficulty_hex,
        number_hex,
        gas_limit_hex,
        gas_used_hex,
        timestamp_hex,
        extra_data_hex,
        mix_hash_hex,
        nonce_hex,
        try optionalQuantityJson(&base_fee_buf, block.header.base_fee_per_gas),
        try optionalHashJson(&withdrawals_root_buf, block.header.withdrawals_root),
        try optionalQuantityJson(&blob_gas_used_buf, block.header.blob_gas_used),
        try optionalQuantityJson(&excess_blob_gas_buf, block.header.excess_blob_gas),
        try optionalHashJson(&beacon_root_buf, block.header.parent_beacon_block_root),
        try optionalHashJson(&requests_hash_buf, block.header.requests_hash),
        try optionalHashJson(&access_list_hash_buf, block.header.block_access_list_hash),
        withdrawals_hex,
        size_hex,
        try optionalQuantityJson(&total_diff_buf, block.total_difficulty),
    });
}

/// Get block by number (canonical chain)
export fn blockchain_get_block_by_number(
    handle: ?BlockchainHandle,
    number: u64,
    out_block_ptr: ?[*]u8,
) callconv(.c) c_int {
    const chain = chainFrom(handle) orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;
    const out_block = out_block_ptr orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;

    const block = chain.getBlockByNumber(number) catch |err| {
        if (err == error.RpcPending) return BLOCKCHAIN_ERROR_RPC_PENDING;
        return BLOCKCHAIN_ERROR_INVALID_INPUT;
    } orelse return BLOCKCHAIN_ERROR_BLOCK_NOT_FOUND;

    const allocator = getAllocator();
    const json = formatBlockJson(allocator, block) catch return BLOCKCHAIN_ERROR_OUT_OF_MEMORY;
    defer allocator.free(json);

    if (json.len >= MAX_BLOCK_JSON) return BLOCKCHAIN_ERROR_OUTPUT_TOO_SMALL;
    @memcpy(out_block[0..json.len], json);
    out_block[json.len] = 0;

    return BLOCKCHAIN_SUCCESS;
}

/// Get block by hash
export fn blockchain_get_block_by_hash(
    handle: ?BlockchainHandle,
    block_hash_ptr: ?[*]const u8,
    out_block_ptr: ?[*]u8,
) callconv(.c) c_int {
    const chain = chainFrom(handle) orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;
    const block_hash = block_hash_ptr orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;
    const out_block = out_block_ptr orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;

    var hash: Hash.Hash = undefined;
    @memcpy(hash[0..], block_hash[0..Hash.SIZE]);

    const block = chain.getBlockByHash(hash) catch |err| {
        if (err == error.RpcPending) return BLOCKCHAIN_ERROR_RPC_PENDING;
        return BLOCKCHAIN_ERROR_INVALID_INPUT;
    } orelse return BLOCKCHAIN_ERROR_BLOCK_NOT_FOUND;

    const allocator = getAllocator();
    const json = formatBlockJson(allocator, block) catch return BLOCKCHAIN_ERROR_OUT_OF_MEMORY;
    defer allocator.free(json);

    if (json.len >= MAX_BLOCK_JSON) return BLOCKCHAIN_ERROR_OUTPUT_TOO_SMALL;
    @memcpy(out_block[0..json.len], json);
    out_block[json.len] = 0;

    return BLOCKCHAIN_SUCCESS;
}

/// Put block (stub - returns not implemented)
export fn blockchain_put_block(
    handle: ?BlockchainHandle,
    block_data: ?[*]const u8,
) callconv(.c) c_int {
    _ = handle;
    _ = block_data;
    return BLOCKCHAIN_ERROR_NOT_IMPLEMENTED;
}

/// Set canonical head (stub - returns not implemented)
export fn blockchain_set_canonical_head(
    handle: ?BlockchainHandle,
    block_hash_ptr: ?[*]const u8,
) callconv(.c) c_int {
    _ = handle;
    _ = block_hash_ptr;
    return BLOCKCHAIN_ERROR_NOT_IMPLEMENTED;
}

/// Has block
export fn blockchain_has_block(
    handle: ?BlockchainHandle,
    block_hash_ptr: ?[*]const u8,
) callconv(.c) bool {
    const chain = chainFrom(handle) orelse return false;
    const block_hash = block_hash_ptr orelse return false;

    var hash: Hash.Hash = undefined;
    @memcpy(hash[0..], block_hash[0..Hash.SIZE]);

    return chain.hasBlock(hash);
}

/// Get canonical hash
export fn blockchain_get_canonical_hash(
    handle: ?BlockchainHandle,
    number: u64,
    out_hash_ptr: ?[*]u8,
) callconv(.c) c_int {
    const chain = chainFrom(handle) orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;
    const out_hash = out_hash_ptr orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;

    const hash = chain.getCanonicalHash(number) orelse return BLOCKCHAIN_ERROR_BLOCK_NOT_FOUND;

    @memcpy(out_hash[0..Hash.SIZE], hash[0..]);
    return BLOCKCHAIN_SUCCESS;
}

/// Get head block number
export fn blockchain_get_head_block_number(
    handle: ?BlockchainHandle,
    out_number_ptr: ?*u64,
) callconv(.c) c_int {
    const chain = chainFrom(handle) orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;
    const out_number = out_number_ptr orelse return BLOCKCHAIN_ERROR_INVALID_INPUT;

    const head_number = chain.getHeadBlockNumber() orelse return BLOCKCHAIN_ERROR_BLOCK_NOT_FOUND;
    out_number.* = head_number;
    return BLOCKCHAIN_SUCCESS;
}

/// Orphan count
export fn blockchain_orphan_count(handle: ?BlockchainHandle) callconv(.c) usize {
    const chain = chainFrom(handle) orelse return 0;
    return chain.orphanCount();
}

/// Is fork block
export fn blockchain_is_fork_block(
    handle: ?BlockchainHandle,
    number: u64,
) callconv(.c) bool {
    const chain = chainFrom(handle) orelse return false;
    return chain.isForkBlock(number);
}

// ============================================================================
// Tests (run by `zig build test-ffi`, part of `zig build test`)
// ============================================================================

test "blockchain C API - NULL handles are rejected, not dereferenced" {
    blockchain_destroy(null);
    fork_block_cache_destroy(null);
    try std.testing.expectEqual(@as(?BlockchainHandle, null), blockchain_create_with_fork(null));
    var out: [MAX_BLOCK_JSON]u8 = undefined;
    try std.testing.expectEqual(BLOCKCHAIN_ERROR_INVALID_INPUT, blockchain_get_block_by_number(null, 5, &out));
    try std.testing.expectEqual(@as(usize, 0), blockchain_local_block_count(null));
    try std.testing.expect(!blockchain_is_fork_block(null, 5));

    const chain = blockchain_create() orelse return error.TestUnexpectedResult;
    defer blockchain_destroy(chain);
    try std.testing.expectEqual(BLOCKCHAIN_ERROR_INVALID_INPUT, blockchain_get_block_by_number(chain, 5, null));
}

test "blockchain C API - fork cache round trip through handles" {
    const cache = fork_block_cache_create(0, 0, 0, 1000) orelse return error.TestUnexpectedResult;
    defer fork_block_cache_destroy(cache);
    const chain = blockchain_create_with_fork(cache) orelse return error.TestUnexpectedResult;
    defer blockchain_destroy(chain);
    try std.testing.expect(blockchain_is_fork_block(chain, 1000));
    try std.testing.expect(!blockchain_is_fork_block(chain, 1001));
}

test "blockchain C API - fork block JSON keeps header extensions and withdrawals" {
    const cache = fork_block_cache_create(0, 0, 0, 1000) orelse return error.TestUnexpectedResult;
    defer fork_block_cache_destroy(cache);
    const chain = blockchain_create_with_fork(cache) orelse return error.TestUnexpectedResult;
    defer blockchain_destroy(chain);

    var out: [MAX_BLOCK_JSON]u8 = undefined;
    try std.testing.expectEqual(BLOCKCHAIN_ERROR_RPC_PENDING, blockchain_get_block_by_number(chain, 7, &out));

    var request_id: u64 = 0;
    var method: [64]u8 = undefined;
    var method_len: usize = 0;
    var params: [256]u8 = undefined;
    var params_len: usize = 0;
    try std.testing.expectEqual(BLOCKCHAIN_SUCCESS, fork_block_cache_next_request(cache, &request_id, &method, method.len, &method_len, &params, params.len, &params_len));

    const response =
        \\{"hash":"0x1111111111111111111111111111111111111111111111111111111111111111","number":"0x7","baseFeePerGas":"0x3b9aca00",
        \\"withdrawalsRoot":"0x2222222222222222222222222222222222222222222222222222222222222222",
        \\"blobGasUsed":"0x20000","excessBlobGas":"0x0",
        \\"parentBeaconBlockRoot":"0x3333333333333333333333333333333333333333333333333333333333333333",
        \\"requestsHash":"0x4444444444444444444444444444444444444444444444444444444444444444",
        \\"blockAccessListHash":"0x5555555555555555555555555555555555555555555555555555555555555555",
        \\"withdrawals":[{"index":"0x1","validatorIndex":"0x2","address":"0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","amount":"0x7f"}]}
    ;
    try std.testing.expectEqual(BLOCKCHAIN_SUCCESS, fork_block_cache_continue(cache, request_id, response.ptr, response.len));
    try std.testing.expectEqual(BLOCKCHAIN_SUCCESS, blockchain_get_block_by_number(chain, 7, &out));

    const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, std.mem.sliceTo(&out, 0), .{});
    defer parsed.deinit();
    const expected = [_][2][]const u8{
        .{ "baseFeePerGas", "0x3b9aca00" },
        .{ "withdrawalsRoot", "0x2222222222222222222222222222222222222222222222222222222222222222" },
        .{ "blobGasUsed", "0x20000" },
        .{ "excessBlobGas", "0x0" },
        .{ "parentBeaconBlockRoot", "0x3333333333333333333333333333333333333333333333333333333333333333" },
        .{ "requestsHash", "0x4444444444444444444444444444444444444444444444444444444444444444" },
        .{ "blockAccessListHash", "0x5555555555555555555555555555555555555555555555555555555555555555" },
        .{ "withdrawals", "0xd9d8010294aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa7f" },
    };
    for (expected) |field| {
        const value = parsed.value.object.get(field[0]) orelse return error.TestUnexpectedResult;
        if (value != .string) return error.TestUnexpectedResult;
        try std.testing.expectEqualStrings(field[1], value.string);
    }
    try std.testing.expect(parsed.value.object.get("totalDifficulty").? == .null);
}

test "blockchain C API - largest consensus-valid block fits the output buffer" {
    const max_withdrawal = BlockBody.Withdrawal{
        .index = std.math.maxInt(u64),
        .validator_index = std.math.maxInt(u64),
        .amount = std.math.maxInt(u64),
    };
    const withdrawals: [16]BlockBody.Withdrawal = @splat(max_withdrawal);
    const extra_data: [32]u8 = @splat(0xff);
    const json = try formatBlockJson(std.testing.allocator, .{
        .header = .{
            .difficulty = std.math.maxInt(u256),
            .number = std.math.maxInt(u64),
            .gas_limit = std.math.maxInt(u64),
            .gas_used = std.math.maxInt(u64),
            .timestamp = std.math.maxInt(u64),
            .extra_data = &extra_data,
            .base_fee_per_gas = std.math.maxInt(u256),
            .withdrawals_root = @splat(0xff),
            .blob_gas_used = std.math.maxInt(u64),
            .excess_blob_gas = std.math.maxInt(u64),
            .parent_beacon_block_root = @splat(0xff),
            .requests_hash = @splat(0xff),
            .block_access_list_hash = @splat(0xff),
        },
        .body = .{ .withdrawals = &withdrawals },
        .hash = @splat(0xff),
        .size = std.math.maxInt(u64),
        .total_difficulty = std.math.maxInt(u256),
    });
    defer std.testing.allocator.free(json);
    try std.testing.expect(json.len < MAX_BLOCK_JSON);
}

test "blockchain C API - typed RpcClient withdrawals round trip as RLP" {
    for ([_][]const u8{
        "0x", // absent
        "0xc0", // present, empty
        "0xd9d8010294aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa7f",
        "0xe1e0808890abcdef0123456794bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb80",
    }) |encoded| {
        const cache = fork_block_cache_create(0, 0, 0, 1000) orelse return error.TestUnexpectedResult;
        defer fork_block_cache_destroy(cache);
        const chain = blockchain_create_with_fork(cache) orelse return error.TestUnexpectedResult;
        defer blockchain_destroy(chain);

        var out: [MAX_BLOCK_JSON]u8 = undefined;
        try std.testing.expectEqual(BLOCKCHAIN_ERROR_RPC_PENDING, blockchain_get_block_by_number(chain, 7, &out));
        var request_id: u64 = 0;
        var method: [64]u8 = undefined;
        var method_len: usize = 0;
        var params: [256]u8 = undefined;
        var params_len: usize = 0;
        try std.testing.expectEqual(BLOCKCHAIN_SUCCESS, fork_block_cache_next_request(cache, &request_id, &method, method.len, &method_len, &params, params.len, &params_len));

        const response = try std.fmt.allocPrint(std.testing.allocator,
            \\{{"hash":"0x1111111111111111111111111111111111111111111111111111111111111111","number":"0x7","withdrawals":"{s}"}}
        , .{encoded});
        defer std.testing.allocator.free(response);
        try std.testing.expectEqual(BLOCKCHAIN_SUCCESS, fork_block_cache_continue(cache, request_id, response.ptr, response.len));
        try std.testing.expectEqual(BLOCKCHAIN_SUCCESS, blockchain_get_block_by_number(chain, 7, &out));
        const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, std.mem.sliceTo(&out, 0), .{});
        defer parsed.deinit();
        const withdrawals = parsed.value.object.get("withdrawals") orelse return error.TestUnexpectedResult;
        if (withdrawals != .string) return error.TestUnexpectedResult;
        try std.testing.expectEqualStrings(encoded, withdrawals.string);
    }
}
