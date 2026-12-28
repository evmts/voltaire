//! Block returned by a node, with the memory that holds it.

const std = @import("std");
const Response = @import("provider").Response;
const LightBlock = @import("LightBlock.zig");

const StreamBlock = @This();

light: LightBlock,
/// The block as the node sent it. `transactions` holds hashes unless
/// transactions were requested.
json: std.json.Value,
/// Receipts in transaction order. Empty unless receipts were requested.
receipts: []const std.json.Value = &.{},
/// Owns `json`, `receipts` and `receipt_responses`.
response: Response,
/// Own what `receipts` points to.
receipt_responses: []const Response = &.{},

pub fn deinit(self: StreamBlock) void {
    for (self.receipt_responses) |response| response.deinit();
    self.response.deinit();
}
