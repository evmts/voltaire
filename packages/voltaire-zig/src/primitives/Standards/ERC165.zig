//! ERC-165 encodes a bytes4 argument left-aligned in its ABI word.
const abi = @import("abi.zig");

pub fn encodeSupportsInterface(out: []u8, id: [4]u8) abi.Error![]const u8 {
    return abi.call(out, 0x01ffc9a7, &.{.{ .fixed = id ++ @as([28]u8, @splat(0)) }});
}

pub const decodeSupportsInterface = abi.boolean;
