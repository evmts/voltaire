//! ERC-721 calls and events. Unlike ERC-20, the token ID is indexed.
const abi = @import("abi.zig");
const Address = abi.Address;
const Word = abi.Word;
const Error = abi.Error;

pub fn encodeOwnerOf(out: []u8, token_id: u256) Error![]const u8 {
    return abi.call(out, 0x6352211e, &.{abi.number(token_id)});
}

pub fn decodeOwnerOfResult(data: []const u8) Error!Address {
    if (data.len != 32) return error.InvalidEncoding;
    return abi.asAddress(data[0..32].*);
}

pub fn encodeTokenURI(out: []u8, token_id: u256) Error![]const u8 {
    return abi.call(out, 0xc87b56dd, &.{abi.number(token_id)});
}

pub const decodeTokenURIResult = abi.string;

/// Null selects the three-argument overload. An empty byte slice still selects the four-argument overload.
pub fn encodeSafeTransferFrom(out: []u8, from: Address, to: Address, token_id: u256, data: ?[]const u8) Error![]const u8 {
    if (data) |payload| return abi.call(out, 0xb88d4fde, &.{ abi.address(from), abi.address(to), abi.number(token_id), .{ .bytes = payload } });
    return abi.call(out, 0x42842e0e, &.{ abi.address(from), abi.address(to), abi.number(token_id) });
}

pub const Transfer = struct { from: Address, to: Address, token_id: u256 };
pub const Approval = struct { owner: Address, approved: Address, token_id: u256 };
pub const decodeApprovalForAllEvent = abi.decodeApprovalForAllEvent;

pub fn decodeTransferEvent(topics: []const Word, data: []const u8) Error!Transfer {
    try abi.event(topics, 4, abi.transfer);
    if (data.len != 0) return error.InvalidEncoding;
    return .{ .from = try abi.asAddress(topics[1]), .to = try abi.asAddress(topics[2]), .token_id = try abi.uint(&topics[3]) };
}

pub fn decodeApprovalEvent(topics: []const Word, data: []const u8) Error!Approval {
    try abi.event(topics, 4, abi.approval);
    if (data.len != 0) return error.InvalidEncoding;
    return .{ .owner = try abi.asAddress(topics[1]), .approved = try abi.asAddress(topics[2]), .token_id = try abi.uint(&topics[3]) };
}

pub const decodeSafeTransferFromResult = abi.voidResult;
