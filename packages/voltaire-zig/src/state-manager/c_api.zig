//! State Manager C API
//!
//! FFI exports for StateManager operations with async request/continue support.
//! Provides create/destroy, state access, checkpoint, and snapshot operations.
//!
//! ## Memory Model
//! - Zig allocates StateManager instances (opaque pointers to TypeScript)
//! - TypeScript owns string buffers (passed as [*:0]const u8)
//! - Async RPC is driven by fork_backend_next_request / fork_backend_continue
//!
//! ## Async Pattern
//! 1. TS calls a sync getter (balance/code/storage); Zig returns RPC_PENDING on cache miss
//! 2. TS calls fork_backend_next_request() to get method + params + request_id
//! 3. TS performs RPC, then calls fork_backend_continue(request_id, response_bytes)
//! 4. TS retries the original getter, now served from cache

const std = @import("std");
const primitives = @import("primitives");
const state_manager_mod = @import("state-manager");

const Address = primitives.Address;
const StateManager = state_manager_mod.StateManager;
const ForkBackend = state_manager_mod.ForkBackend;
const RpcClient = state_manager_mod.RpcClient;

// Provide a no-op entry to satisfy WASI libc linkage for reactor-style WASM builds.
pub fn main() callconv(.c) void {}

// ============================================================================
// Error Codes
// ============================================================================

pub const STATE_MANAGER_SUCCESS: c_int = 0;
pub const STATE_MANAGER_ERROR_INVALID_INPUT: c_int = -1;
pub const STATE_MANAGER_ERROR_OUT_OF_MEMORY: c_int = -2;
pub const STATE_MANAGER_ERROR_INVALID_SNAPSHOT: c_int = -3;
pub const STATE_MANAGER_ERROR_RPC_FAILED: c_int = -4;
pub const STATE_MANAGER_ERROR_INVALID_HEX: c_int = -5;
pub const STATE_MANAGER_ERROR_RPC_PENDING: c_int = -6;
pub const STATE_MANAGER_ERROR_NO_PENDING_REQUEST: c_int = -7;
pub const STATE_MANAGER_ERROR_OUTPUT_TOO_SMALL: c_int = -8;
pub const STATE_MANAGER_ERROR_INVALID_REQUEST: c_int = -9;

// ============================================================================
// Opaque Handle Types
// ============================================================================

// C callers may pass NULL, so exported pointers are optional. A non-optional
// pointer parameter is marked nonnull and the optimizer may delete its check.

/// Opaque handle to StateManager (returned as *anyopaque to TypeScript)
pub const StateManagerHandle = *anyopaque;

/// Opaque handle to ForkBackend
pub const ForkBackendHandle = *anyopaque;

// ============================================================================
// Callback Types
// ============================================================================

/// Async result callback for state operations
/// Called when async RPC completes: callback(request_id, result_hex, error_code)
pub const StateResultCallback = *const fn (
    request_id: [*:0]const u8,
    result_hex: [*:0]const u8,
    error_code: c_int,
) callconv(.c) void;

/// Async bytes result callback (for code)
pub const CodeResultCallback = *const fn (
    request_id: [*:0]const u8,
    result_ptr: [*]const u8,
    result_len: usize,
    error_code: c_int,
) callconv(.c) void;

// ============================================================================
// Global Allocator (Thread-local for now)
// ============================================================================

// Statically initialized: a lazy check-then-set init races when two threads
// make their first C-API call concurrently and wipes live allocator state.
var gpa_instance: std.heap.DebugAllocator(.{}) = .{};

fn getAllocator() std.mem.Allocator {
    return gpa_instance.allocator();
}

// ============================================================================
// StateManager Lifecycle
// ============================================================================

/// Create StateManager without fork backend (in-memory only)
/// Returns opaque handle, null on failure
export fn state_manager_create() callconv(.c) ?StateManagerHandle {
    const allocator = getAllocator();
    const manager = allocator.create(StateManager) catch return null;
    manager.* = StateManager.init(allocator, null) catch {
        allocator.destroy(manager);
        return null;
    };
    return @ptrCast(manager);
}

/// Create StateManager with fork backend
/// fork_backend: Opaque handle from fork_backend_create()
export fn state_manager_create_with_fork(
    fork_backend: ?ForkBackendHandle,
) callconv(.c) ?StateManagerHandle {
    if (fork_backend == null) {
        return null;
    }

    const allocator = getAllocator();

    const manager = allocator.create(StateManager) catch {
        return null;
    };

    const fork: *ForkBackend = @ptrCast(@alignCast(fork_backend.?));

    manager.* = StateManager.init(allocator, fork) catch {
        allocator.destroy(manager);
        return null;
    };

    return @ptrCast(manager);
}

/// Destroy StateManager and free resources
export fn state_manager_destroy(handle: ?StateManagerHandle) callconv(.c) void {
    if (handle == null) {
        return;
    }
    const allocator = getAllocator();
    const manager: *StateManager = @ptrCast(@alignCast(handle.?));
    manager.deinit();
    allocator.destroy(manager);
}

// ============================================================================
// ForkBackend Lifecycle
// ============================================================================

/// Create ForkBackend (async request/continue)
/// rpc_client_ptr/rpc_vtable are ignored (kept for ABI compatibility)
/// block_tag: "latest", "0x123...", etc.
/// max_cache_size: LRU cache limit
/// Recorded mock data (set via mock_data_load FFI)
var recorded_mock_data: ?*const RecordedMockData = null;

const RecordedMockData = struct {
    num_accounts: u32,
    num_blocks: u32,
    fork_block_number: u64,
    data_ptr: [*]const u8, // Points to serialized account/block data
    data_len: usize,
};

/// Load recorded mock data from TypeScript
export fn mock_data_load(
    num_accounts: u32,
    num_blocks: u32,
    fork_block_number: u64,
    data_ptr: [*]const u8,
    data_len: usize,
) callconv(.c) void {
    // Replace, not leak, any previously loaded recording.
    mock_data_clear();
    const data = getAllocator().create(RecordedMockData) catch return;
    data.* = .{
        .num_accounts = num_accounts,
        .num_blocks = num_blocks,
        .fork_block_number = fork_block_number,
        .data_ptr = data_ptr,
        .data_len = data_len,
    };
    recorded_mock_data = data;
}

/// Clear recorded mock data
export fn mock_data_clear() callconv(.c) void {
    if (recorded_mock_data) |data| {
        getAllocator().destroy(data);
        recorded_mock_data = null;
    }
}

export fn fork_backend_create(
    rpc_client_ptr: ?*anyopaque,
    rpc_vtable: ?*const RpcClient.VTable,
    block_tag: ?[*:0]const u8,
    max_cache_size: usize,
) callconv(.c) ?ForkBackendHandle {
    _ = rpc_client_ptr;
    _ = rpc_vtable;

    // MVP: Allow null pointers for async request/continue path
    // if (rpc_ptr_int == 0) {
    //     return null;
    // }
    if (block_tag == null) {
        return null;
    }

    const allocator = getAllocator();
    const backend = allocator.create(ForkBackend) catch {
        return null;
    };

    const block_tag_slice = std.mem.span(block_tag.?);

    backend.* = ForkBackend.init(
        allocator,
        block_tag_slice,
        .{ .max_size = max_cache_size },
    ) catch {
        allocator.destroy(backend);
        return null;
    };

    return @ptrCast(backend);
}

/// Destroy ForkBackend
export fn fork_backend_destroy(handle: ?ForkBackendHandle) callconv(.c) void {
    if (handle == null) {
        return;
    }
    const allocator = getAllocator();
    const backend: *ForkBackend = @ptrCast(@alignCast(handle.?));
    backend.deinit();
    allocator.destroy(backend);
}

/// Clear fork backend caches
export fn fork_backend_clear_cache(handle: ?ForkBackendHandle) callconv(.c) void {
    if (handle == null) {
        return;
    }
    const backend: *ForkBackend = @ptrCast(@alignCast(handle.?));
    backend.clearCaches();
}

/// Get next pending fork backend RPC request (method + params)
/// Returns STATE_MANAGER_SUCCESS when a request is available.
export fn fork_backend_next_request(
    handle: ?ForkBackendHandle,
    out_request_id: ?*u64,
    out_method: ?[*]u8,
    method_buf_len: usize,
    out_method_len: ?*usize,
    out_params: ?[*]u8,
    params_buf_len: usize,
    out_params_len: ?*usize,
) callconv(.c) c_int {
    if (handle == null) return STATE_MANAGER_ERROR_INVALID_INPUT;
    if (out_request_id == null) return STATE_MANAGER_ERROR_INVALID_INPUT;
    if (out_method == null) return STATE_MANAGER_ERROR_INVALID_INPUT;
    if (out_method_len == null) return STATE_MANAGER_ERROR_INVALID_INPUT;
    if (out_params == null) return STATE_MANAGER_ERROR_INVALID_INPUT;
    if (out_params_len == null) return STATE_MANAGER_ERROR_INVALID_INPUT;

    const backend: *ForkBackend = @ptrCast(@alignCast(handle.?));
    const request = backend.peekNextRequest() orelse return STATE_MANAGER_ERROR_NO_PENDING_REQUEST;

    const method = switch (request.kind) {
        .account_proof, .storage_proof => "eth_getProof",
        .code => "eth_getCode",
    };

    out_method_len.?.* = method.len;
    out_params_len.?.* = request.params_json.len;

    if (method_buf_len < method.len) return STATE_MANAGER_ERROR_OUTPUT_TOO_SMALL;
    if (params_buf_len < request.params_json.len) return STATE_MANAGER_ERROR_OUTPUT_TOO_SMALL;

    _ = backend.nextRequest(); // dequeue now that buffers are sufficient

    @memcpy(out_method.?[0..method.len], method);
    @memcpy(out_params.?[0..request.params_json.len], request.params_json);
    out_request_id.?.* = request.id;

    return STATE_MANAGER_SUCCESS;
}

/// Continue an async fork backend request with JSON response bytes.
export fn fork_backend_continue(
    handle: ?ForkBackendHandle,
    request_id: u64,
    response_ptr: ?[*]const u8,
    response_len: usize,
) callconv(.c) c_int {
    if (handle == null) return STATE_MANAGER_ERROR_INVALID_INPUT;
    if (response_ptr == null) return STATE_MANAGER_ERROR_INVALID_INPUT;

    const backend: *ForkBackend = @ptrCast(@alignCast(handle.?));
    const response = response_ptr.?[0..response_len];
    backend.continueRequest(request_id, response) catch |err| {
        return switch (err) {
            error.InvalidRequest => STATE_MANAGER_ERROR_INVALID_REQUEST,
            else => STATE_MANAGER_ERROR_RPC_FAILED,
        };
    };

    return STATE_MANAGER_SUCCESS;
}

// ============================================================================
// Synchronous State Operations (In-Memory)
// ============================================================================

/// Get balance (sync version - returns 0 if needs async fetch)
/// Returns hex string in out_buffer (must be at least 67 bytes: "0x" + 64 hex digits + null)
export fn state_manager_get_balance_sync(
    handle: ?StateManagerHandle,
    address_hex: ?[*:0]const u8,
    out_buffer: ?[*]u8,
    buffer_len: usize,
) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (address_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (out_buffer == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (buffer_len < 67) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }

    const manager: *StateManager = @ptrCast(@alignCast(handle.?));

    const allocator = getAllocator();

    // Parse address
    const addr_slice = std.mem.span(address_hex.?);

    const addr = Address.fromHex(addr_slice) catch {
        return STATE_MANAGER_ERROR_INVALID_HEX;
    };

    // Get balance
    const balance = manager.getBalance(addr) catch |err| {
        if (err == error.RpcPending) return STATE_MANAGER_ERROR_RPC_PENDING;
        return STATE_MANAGER_ERROR_RPC_FAILED;
    };

    // Convert to hex
    var hex_buffer: [66]u8 = undefined; // "0x" + 64 hex digits
    const hex_str = std.fmt.bufPrint(&hex_buffer, "0x{x:0>64}", .{balance}) catch return STATE_MANAGER_ERROR_OUTPUT_TOO_SMALL;

    @memcpy(out_buffer.?[0..hex_str.len], hex_str);
    out_buffer.?[hex_str.len] = 0; // Null terminator

    _ = allocator;
    return STATE_MANAGER_SUCCESS;
}

/// Set balance. Returns STATE_MANAGER_ERROR_RPC_PENDING until a fork account is loaded.
export fn state_manager_set_balance(
    handle: ?StateManagerHandle,
    address_hex: ?[*:0]const u8,
    balance_hex: ?[*:0]const u8,
) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (address_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (balance_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }

    const manager: *StateManager = @ptrCast(@alignCast(handle.?));

    // Parse address
    const addr_slice = std.mem.span(address_hex.?);
    const addr = Address.fromHex(addr_slice) catch return STATE_MANAGER_ERROR_INVALID_HEX;

    // Parse balance
    const balance_slice = std.mem.span(balance_hex.?);
    const balance = std.fmt.parseInt(u256, balance_slice, 0) catch return STATE_MANAGER_ERROR_INVALID_HEX;

    // Set balance
    manager.setBalance(addr, balance) catch |err| {
        // A fork account has to be loaded before one of its fields can change.
        if (err == error.RpcPending) return STATE_MANAGER_ERROR_RPC_PENDING;
        return STATE_MANAGER_ERROR_OUT_OF_MEMORY;
    };

    return STATE_MANAGER_SUCCESS;
}

/// Get nonce (sync version)
export fn state_manager_get_nonce_sync(
    handle: ?StateManagerHandle,
    address_hex: ?[*:0]const u8,
    out_nonce: ?*u64,
) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (address_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (out_nonce == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }

    const manager: *StateManager = @ptrCast(@alignCast(handle.?));

    // Parse address
    const addr_slice = std.mem.span(address_hex.?);
    const addr = Address.fromHex(addr_slice) catch return STATE_MANAGER_ERROR_INVALID_HEX;

    // Get nonce
    const nonce = manager.getNonce(addr) catch |err| {
        if (err == error.RpcPending) return STATE_MANAGER_ERROR_RPC_PENDING;
        return STATE_MANAGER_ERROR_RPC_FAILED;
    };
    out_nonce.?.* = nonce;

    return STATE_MANAGER_SUCCESS;
}

/// Set nonce. Returns STATE_MANAGER_ERROR_RPC_PENDING until a fork account is loaded.
export fn state_manager_set_nonce(
    handle: ?StateManagerHandle,
    address_hex: ?[*:0]const u8,
    nonce: u64,
) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (address_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }

    const manager: *StateManager = @ptrCast(@alignCast(handle.?));

    // Parse address
    const addr_slice = std.mem.span(address_hex.?);
    const addr = Address.fromHex(addr_slice) catch return STATE_MANAGER_ERROR_INVALID_HEX;

    // Set nonce
    manager.setNonce(addr, nonce) catch |err| {
        // A fork account has to be loaded before one of its fields can change.
        if (err == error.RpcPending) return STATE_MANAGER_ERROR_RPC_PENDING;
        return STATE_MANAGER_ERROR_OUT_OF_MEMORY;
    };

    return STATE_MANAGER_SUCCESS;
}

/// Get storage slot (sync version)
export fn state_manager_get_storage_sync(
    handle: ?StateManagerHandle,
    address_hex: ?[*:0]const u8,
    slot_hex: ?[*:0]const u8,
    out_buffer: ?[*]u8,
    buffer_len: usize,
) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (address_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (slot_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (out_buffer == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (buffer_len < 67) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }

    const manager: *StateManager = @ptrCast(@alignCast(handle.?));

    // Parse address
    const addr_slice = std.mem.span(address_hex.?);
    const addr = Address.fromHex(addr_slice) catch return STATE_MANAGER_ERROR_INVALID_HEX;

    // Parse slot
    const slot_slice = std.mem.span(slot_hex.?);
    const slot = std.fmt.parseInt(u256, slot_slice, 0) catch return STATE_MANAGER_ERROR_INVALID_HEX;

    // Get storage
    const value = manager.getStorage(addr, slot) catch |err| {
        if (err == error.RpcPending) return STATE_MANAGER_ERROR_RPC_PENDING;
        return STATE_MANAGER_ERROR_RPC_FAILED;
    };

    // Convert to hex
    var hex_buffer: [66]u8 = undefined;
    const hex_str = std.fmt.bufPrint(&hex_buffer, "0x{x:0>64}", .{value}) catch return STATE_MANAGER_ERROR_OUTPUT_TOO_SMALL;

    @memcpy(out_buffer.?[0..hex_str.len], hex_str);
    out_buffer.?[hex_str.len] = 0;

    return STATE_MANAGER_SUCCESS;
}

/// Set storage slot (always sync)
export fn state_manager_set_storage(
    handle: ?StateManagerHandle,
    address_hex: ?[*:0]const u8,
    slot_hex: ?[*:0]const u8,
    value_hex: ?[*:0]const u8,
) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (address_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (slot_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (value_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }

    const manager: *StateManager = @ptrCast(@alignCast(handle.?));

    // Parse address
    const addr_slice = std.mem.span(address_hex.?);
    const addr = Address.fromHex(addr_slice) catch return STATE_MANAGER_ERROR_INVALID_HEX;

    // Parse slot
    const slot_slice = std.mem.span(slot_hex.?);
    const slot = std.fmt.parseInt(u256, slot_slice, 0) catch return STATE_MANAGER_ERROR_INVALID_HEX;

    // Parse value
    const value_slice = std.mem.span(value_hex.?);
    const value = std.fmt.parseInt(u256, value_slice, 0) catch return STATE_MANAGER_ERROR_INVALID_HEX;

    // Set storage
    manager.setStorage(addr, slot, value) catch return STATE_MANAGER_ERROR_OUT_OF_MEMORY;

    return STATE_MANAGER_SUCCESS;
}

/// Get code length (sync, returns 0 if not cached)
export fn state_manager_get_code_len_sync(
    handle: ?StateManagerHandle,
    address_hex: ?[*:0]const u8,
    out_len: ?*usize,
) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (address_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (out_len == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }

    const manager: *StateManager = @ptrCast(@alignCast(handle.?));

    // Parse address
    const addr_slice = std.mem.span(address_hex.?);
    const addr = Address.fromHex(addr_slice) catch return STATE_MANAGER_ERROR_INVALID_HEX;

    // Get code
    const code = manager.getCode(addr) catch |err| {
        if (err == error.RpcPending) return STATE_MANAGER_ERROR_RPC_PENDING;
        out_len.?.* = 0;
        return STATE_MANAGER_ERROR_RPC_FAILED;
    };
    out_len.?.* = code.len;

    return STATE_MANAGER_SUCCESS;
}

/// Get code bytes (sync, caller must allocate buffer)
export fn state_manager_get_code_sync(
    handle: ?StateManagerHandle,
    address_hex: ?[*:0]const u8,
    out_buffer: ?[*]u8,
    buffer_len: usize,
) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (address_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (out_buffer == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }

    const manager: *StateManager = @ptrCast(@alignCast(handle.?));

    // Parse address
    const addr_slice = std.mem.span(address_hex.?);
    const addr = Address.fromHex(addr_slice) catch return STATE_MANAGER_ERROR_INVALID_HEX;

    // Get code
    const code = manager.getCode(addr) catch |err| {
        if (err == error.RpcPending) return STATE_MANAGER_ERROR_RPC_PENDING;
        return STATE_MANAGER_ERROR_RPC_FAILED;
    };

    if (code.len > buffer_len) return STATE_MANAGER_ERROR_INVALID_INPUT;

    @memcpy(out_buffer.?[0..code.len], code);

    return STATE_MANAGER_SUCCESS;
}

/// Set code (always sync)
export fn state_manager_set_code(
    handle: ?StateManagerHandle,
    address_hex: ?[*:0]const u8,
    code_ptr: ?[*]const u8,
    code_len: usize,
) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (address_hex == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (code_ptr == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }

    const manager: *StateManager = @ptrCast(@alignCast(handle.?));

    // Parse address
    const addr_slice = std.mem.span(address_hex.?);
    const addr = Address.fromHex(addr_slice) catch return STATE_MANAGER_ERROR_INVALID_HEX;

    // Set code
    const code = code_ptr.?[0..code_len];
    manager.setCode(addr, code) catch return STATE_MANAGER_ERROR_OUT_OF_MEMORY;

    return STATE_MANAGER_SUCCESS;
}

// ============================================================================
// Checkpoint Operations
// ============================================================================

/// Create checkpoint (for revert/commit)
export fn state_manager_checkpoint(handle: ?StateManagerHandle) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    const manager: *StateManager = @ptrCast(@alignCast(handle.?));
    manager.checkpoint() catch return STATE_MANAGER_ERROR_OUT_OF_MEMORY;
    return STATE_MANAGER_SUCCESS;
}

/// Revert to last checkpoint
export fn state_manager_revert(handle: ?StateManagerHandle) callconv(.c) void {
    if (handle == null) {
        return;
    }
    const manager: *StateManager = @ptrCast(@alignCast(handle.?));
    manager.revert();
}

/// Commit last checkpoint (merge into parent)
export fn state_manager_commit(handle: ?StateManagerHandle) callconv(.c) void {
    if (handle == null) {
        return;
    }
    const manager: *StateManager = @ptrCast(@alignCast(handle.?));
    manager.commit();
}

// ============================================================================
// Snapshot Operations (for tevm_snapshot/tevm_revert)
// ============================================================================

/// Create snapshot, returns snapshot ID (or 0 on failure)
export fn state_manager_snapshot(
    handle: ?StateManagerHandle,
    out_snapshot_id: ?*u64,
) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    if (out_snapshot_id == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    const manager: *StateManager = @ptrCast(@alignCast(handle.?));
    const snapshot_id = manager.snapshot() catch return STATE_MANAGER_ERROR_OUT_OF_MEMORY;
    out_snapshot_id.?.* = snapshot_id;
    return STATE_MANAGER_SUCCESS;
}

/// Revert to snapshot ID
export fn state_manager_revert_to_snapshot(
    handle: ?StateManagerHandle,
    snapshot_id: u64,
) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    const manager: *StateManager = @ptrCast(@alignCast(handle.?));
    manager.revertToSnapshot(snapshot_id) catch return STATE_MANAGER_ERROR_INVALID_SNAPSHOT;
    return STATE_MANAGER_SUCCESS;
}

// ============================================================================
// Cache Management
// ============================================================================

/// Clear all caches (normal + fork).
/// Returns STATE_MANAGER_ERROR_OUT_OF_MEMORY, with every cache unchanged, when
/// an open checkpoint needs undo space that cannot be allocated.
export fn state_manager_clear_caches(handle: ?StateManagerHandle) callconv(.c) c_int {
    if (handle == null) {
        return STATE_MANAGER_ERROR_INVALID_INPUT;
    }
    const manager: *StateManager = @ptrCast(@alignCast(handle.?));
    manager.clearCaches() catch return STATE_MANAGER_ERROR_OUT_OF_MEMORY;

    return STATE_MANAGER_SUCCESS;
}

/// Clear only fork cache
export fn state_manager_clear_fork_cache(handle: ?StateManagerHandle) callconv(.c) void {
    if (handle == null) {
        return;
    }
    const manager: *StateManager = @ptrCast(@alignCast(handle.?));
    manager.clearForkCache();
}

test "state-manager C API - repeated mock_data_load does not leak" {
    const bytes = [_]u8{0};
    mock_data_load(0, 0, 1, &bytes, bytes.len);
    mock_data_load(0, 0, 2, &bytes, bytes.len);
    try std.testing.expectEqual(@as(u64, 2), recorded_mock_data.?.fork_block_number);
    mock_data_clear();
    try std.testing.expectEqual(@as(usize, 0), gpa_instance.detectLeaks());
}

test "state-manager C API - clear_caches reports a status and clears under a checkpoint" {
    const handle = state_manager_create() orelse return error.OutOfMemory;
    defer state_manager_destroy(handle);
    const address = "0x1111111111111111111111111111111111111111";
    try std.testing.expectEqual(STATE_MANAGER_SUCCESS, state_manager_set_nonce(handle, address, 7));
    try std.testing.expectEqual(STATE_MANAGER_SUCCESS, state_manager_checkpoint(handle));
    try std.testing.expectEqual(STATE_MANAGER_SUCCESS, state_manager_clear_caches(handle));
    var nonce: u64 = 99;
    try std.testing.expectEqual(STATE_MANAGER_SUCCESS, state_manager_get_nonce_sync(handle, address, &nonce));
    try std.testing.expectEqual(@as(u64, 0), nonce);
    state_manager_revert(handle);
    try std.testing.expectEqual(STATE_MANAGER_SUCCESS, state_manager_get_nonce_sync(handle, address, &nonce));
    try std.testing.expectEqual(@as(u64, 7), nonce);
}

test "state-manager C API - NULL arguments are rejected, not dereferenced" {
    var out: [67]u8 = undefined;
    state_manager_destroy(null);
    fork_backend_destroy(null);
    fork_backend_clear_cache(null);
    try std.testing.expectEqual(@as(?ForkBackendHandle, null), fork_backend_create(null, null, null, 10));
    try std.testing.expectEqual(STATE_MANAGER_ERROR_INVALID_INPUT, fork_backend_continue(null, 1, "x", 1));
    try std.testing.expectEqual(STATE_MANAGER_ERROR_INVALID_INPUT, state_manager_clear_caches(null));
    try std.testing.expectEqual(STATE_MANAGER_ERROR_INVALID_INPUT, state_manager_get_balance_sync(null, "0x00", &out, out.len));

    const manager = state_manager_create() orelse return error.TestUnexpectedResult;
    defer state_manager_destroy(manager);
    try std.testing.expectEqual(STATE_MANAGER_ERROR_INVALID_INPUT, state_manager_get_balance_sync(manager, null, &out, out.len));
    try std.testing.expectEqual(STATE_MANAGER_ERROR_INVALID_INPUT, state_manager_get_balance_sync(manager, "0x00", null, out.len));
}

test "state-manager C API - fork writes wait for the account and keep its other fields" {
    const backend = fork_backend_create(null, null, "latest", 10) orelse return error.TestUnexpectedResult;
    defer fork_backend_destroy(backend);
    const manager = state_manager_create_with_fork(backend) orelse return error.TestUnexpectedResult;
    defer state_manager_destroy(manager);
    const address = "0x0707070707070707070707070707070707070707";

    try std.testing.expectEqual(STATE_MANAGER_ERROR_RPC_PENDING, state_manager_set_balance(manager, address, "0xa"));
    try std.testing.expectEqual(STATE_MANAGER_ERROR_RPC_PENDING, state_manager_set_nonce(manager, address, 9));

    var request_id: u64 = 0;
    var method: [64]u8 = undefined;
    var method_len: usize = 0;
    var params: [256]u8 = undefined;
    var params_len: usize = 0;
    try std.testing.expectEqual(STATE_MANAGER_SUCCESS, fork_backend_next_request(backend, &request_id, &method, method.len, &method_len, &params, params.len, &params_len));
    const response = "{\"nonce\":\"0x3\",\"balance\":\"0x5\"}";
    try std.testing.expectEqual(STATE_MANAGER_SUCCESS, fork_backend_continue(backend, request_id, response, response.len));

    try std.testing.expectEqual(STATE_MANAGER_SUCCESS, state_manager_set_balance(manager, address, "0xa"));
    var nonce: u64 = 0;
    try std.testing.expectEqual(STATE_MANAGER_SUCCESS, state_manager_get_nonce_sync(manager, address, &nonce));
    try std.testing.expectEqual(@as(u64, 3), nonce);
}
