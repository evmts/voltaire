//! ERC-20 calldata, canonical return values and indexed logs.
const abi = @import("abi.zig");
const Address = abi.Address;
const Word = abi.Word;
const Error = abi.Error;

pub fn encodeBalanceOf(out: []u8, owner: Address) Error![]const u8 {
    return abi.call(out, 0x70a08231, &.{abi.address(owner)});
}
pub fn encodeTransfer(out: []u8, to: Address, value: u256) Error![]const u8 {
    return abi.call(out, 0xa9059cbb, &.{ abi.address(to), abi.number(value) });
}
pub fn encodeTransferFrom(out: []u8, from: Address, to: Address, value: u256) Error![]const u8 {
    return abi.call(out, 0x23b872dd, &.{ abi.address(from), abi.address(to), abi.number(value) });
}
pub fn encodeApprove(out: []u8, spender: Address, value: u256) Error![]const u8 {
    return abi.call(out, 0x095ea7b3, &.{ abi.address(spender), abi.number(value) });
}
pub fn encodeAllowance(out: []u8, owner: Address, spender: Address) Error![]const u8 {
    return abi.call(out, 0xdd62ed3e, &.{ abi.address(owner), abi.address(spender) });
}

pub const decodeBalanceOfResult = abi.uint;
pub const decodeAllowanceResult = abi.uint;
pub const decodeTransferResult = abi.boolean;
pub const decodeTransferFromResult = abi.boolean;
pub const decodeApproveResult = abi.boolean;

pub const Transfer = struct { from: Address, to: Address, value: u256 };
pub const Approval = struct { owner: Address, spender: Address, value: u256 };

pub fn decodeTransferEvent(topics: []const Word, data: []const u8) Error!Transfer {
    try abi.event(topics, 3, abi.transfer);
    return .{ .from = try abi.asAddress(topics[1]), .to = try abi.asAddress(topics[2]), .value = try abi.uint(data) };
}

pub fn decodeApprovalEvent(topics: []const Word, data: []const u8) Error!Approval {
    try abi.event(topics, 3, abi.approval);
    return .{ .owner = try abi.asAddress(topics[1]), .spender = try abi.asAddress(topics[2]), .value = try abi.uint(data) };
}
