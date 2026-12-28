//! Provider module - JSON-RPC clients for Ethereum nodes
//!
//! - `Provider`: transport-independent interface with typed helpers
//! - `HttpProvider`: HTTP transport with connection pooling, timeouts and retries
//! - `WebSocketProvider`: WebSocket transport with subscriptions and reconnection
//!
//! ## Usage
//! ```zig
//! const provider = @import("provider");
//!
//! var http = try provider.HttpProvider.init(gpa, io, .{ .url = "https://eth.example.com" });
//! defer http.deinit();
//!
//! const node = http.provider();
//! const block_number = try node.getBlockNumber(gpa);
//! const balance = try node.getBalance(gpa, address, .latest);
//! ```

const std = @import("std");

pub const BlockTag = @import("block_tag.zig").BlockTag;
pub const CallRequest = @import("CallRequest.zig");
pub const HttpProvider = @import("HttpProvider.zig");
pub const Provider = @import("Provider.zig");
pub const Response = @import("Response.zig");
pub const RpcError = @import("RpcError.zig");
pub const WebSocketProvider = @import("WebSocketProvider.zig");
pub const quantity = @import("quantity.zig");

test {
    std.testing.refAllDecls(@This());
    _ = @import("timeout.zig");
    _ = @import("websocket_frame.zig");
}
