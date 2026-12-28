//! Block module - fetch and stream blocks over JSON-RPC
//!
//! - `BlockFetcher`: blocks and receipts by number or hash, with retries
//! - `BlockStream`: backfill a range, or watch the chain and detect reorgs
//! - `LightBlock`: the fields that link blocks into a chain
//!
//! ## Usage
//! ```zig
//! const block = @import("block");
//!
//! var stream = block.BlockStream.init(gpa, io, http.provider());
//!
//! var history = try stream.backfill(.{ .from_block = 0, .to_block = 999 });
//! while (try history.next()) |batch| {
//!     defer batch.deinit(gpa);
//!     for (batch.blocks) |item| index(item.json);
//! }
//!
//! var watch = stream.watch(.{ .include = .receipts });
//! defer watch.deinit();
//! while (true) {
//!     const event = try watch.next();
//!     defer event.deinit(gpa);
//!     switch (event) {
//!         .blocks => |batch| apply(batch.blocks),
//!         .reorg => |reorg| {
//!             revert(reorg.removed); // newest first
//!             apply(reorg.added); // oldest first
//!         },
//!     }
//! }
//! ```

const std = @import("std");

pub const BlockFetcher = @import("BlockFetcher.zig");
pub const BlockStream = @import("BlockStream.zig");
pub const LightBlock = @import("LightBlock.zig");
pub const StreamBlock = @import("StreamBlock.zig");
pub const toLightBlock = LightBlock.fromJson;

test {
    std.testing.refAllDecls(@This());
}
