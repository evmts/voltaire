//! ERC-1155 calls and events. Decoded batches and strings borrow input data.
const abi = @import("abi.zig");
const Address = abi.Address;
const Word = abi.Word;
const Error = abi.Error;

pub const Numbers = abi.Numbers;
pub const decodeBalanceOfResult = abi.uint;
pub const decodeApprovalForAllEvent = abi.decodeApprovalForAllEvent;

pub fn encodeBalanceOf(out: []u8, account: Address, id: u256) Error![]const u8 {
    return abi.call(out, 0x00fdd58e, &.{ abi.address(account), abi.number(id) });
}

pub fn encodeBalanceOfBatch(out: []u8, accounts: []const Address, ids: []const u256) Error![]const u8 {
    if (accounts.len != ids.len) return error.LengthMismatch;
    return abi.call(out, 0x4e1273f4, &.{ .{ .addresses = accounts }, .{ .numbers = ids } });
}

pub fn decodeBalanceOfBatchResult(data: []const u8) Error!Numbers {
    if (data.len < 64 or try abi.uint(data[0..32]) != 32) return error.InvalidEncoding;
    const balances = try abi.readNumbers(data[32..]);
    if (balances.bytes.len != data.len - 64) return error.InvalidEncoding;
    return balances;
}

pub fn encodeSafeTransferFrom(out: []u8, from: Address, to: Address, id: u256, value: u256, data: []const u8) Error![]const u8 {
    return abi.call(out, 0xf242432a, &.{ abi.address(from), abi.address(to), abi.number(id), abi.number(value), .{ .bytes = data } });
}

pub fn encodeSafeBatchTransferFrom(out: []u8, from: Address, to: Address, ids: []const u256, values: []const u256, data: []const u8) Error![]const u8 {
    if (ids.len != values.len) return error.LengthMismatch;
    return abi.call(out, 0x2eb2c2d6, &.{ abi.address(from), abi.address(to), .{ .numbers = ids }, .{ .numbers = values }, .{ .bytes = data } });
}

pub const TransferSingle = struct { operator: Address, from: Address, to: Address, id: u256, value: u256 };
pub const TransferBatch = struct { operator: Address, from: Address, to: Address, ids: Numbers, values: Numbers };
pub const URI = struct { value: []const u8, id: u256 };

pub fn decodeTransferSingleEvent(topics: []const Word, data: []const u8) Error!TransferSingle {
    try abi.event(topics, 4, 0xc3d58168c5ae7397731d063d5bbf3d657854427343f4c083240f7aacaa2d0f62);
    if (data.len != 64) return error.InvalidEncoding;
    return .{ .operator = try abi.asAddress(topics[1]), .from = try abi.asAddress(topics[2]), .to = try abi.asAddress(topics[3]), .id = try abi.uint(data[0..32]), .value = try abi.uint(data[32..]) };
}

pub fn decodeTransferBatchEvent(topics: []const Word, data: []const u8) Error!TransferBatch {
    try abi.event(topics, 4, 0x4a39dc06d4c0dbc64b70af90fd698a233a518aa5d07e595d983b8c0526c8f7fb);
    if (data.len < 128 or try abi.uint(data[0..32]) != 64) return error.InvalidEncoding;
    const ids = try abi.readNumbers(data[64..]);
    const offset = 96 + ids.bytes.len;
    if (try abi.uint(data[32..64]) != offset) return error.InvalidEncoding;
    const values = try abi.readNumbers(data[offset..]);
    if (values.bytes.len != data.len - offset - 32) return error.InvalidEncoding;
    if (ids.len() != values.len()) return error.LengthMismatch;
    return .{ .operator = try abi.asAddress(topics[1]), .from = try abi.asAddress(topics[2]), .to = try abi.asAddress(topics[3]), .ids = ids, .values = values };
}

pub fn decodeURIEvent(topics: []const Word, data: []const u8) Error!URI {
    try abi.event(topics, 2, 0x6bb7ff708619ba0610cba295a58592e0451dee2622938c8755667688daf3529b);
    return .{ .value = try abi.string(data), .id = try abi.uint(&topics[1]) };
}

pub fn encodeURI(out: []u8, id: u256) Error![]const u8 {
    return abi.call(out, 0x0e89341c, &.{abi.number(id)});
}

pub const decodeURIResult = abi.string;
pub const decodeSafeTransferFromResult = abi.voidResult;
pub const decodeSafeBatchTransferFromResult = abi.voidResult;
