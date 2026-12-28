//! DAO hard fork (EIP-779) constants for Ethereum Mainnet.
//!
//! At block 1,920,000 the full balance of every account in `DRAIN_LIST` moves
//! to `REFUND_CONTRACT` as an irregular state change, before any transaction
//! in that block executes. Blocks 1,920,000 through 1,920,009 on the fork
//! chain must carry `DAO_EXTRA_DATA` as their header `extraData`.
//!
//! `DRAIN_LIST` matches `DAODrainList()` in go-ethereum `params/dao.go` and
//! `DAO_ACCOUNTS` in execution-specs `forks/dao_fork/dao.py`, entry for entry
//! and in the same order: 58 child DAOs, each followed by its extraBalance
//! account, ending with TheDAO and its extraBalance account.
//!
//! ## Usage
//! ```zig
//! const Dao = @import("primitives").Dao;
//!
//! if (block_number == Dao.MAINNET_DAO_BLOCK) {
//!     for (Dao.DRAIN_LIST) |address| {
//!         // move balance of `address` to Dao.REFUND_CONTRACT
//!     }
//! }
//! ```

const std = @import("std");
const Address = @import("../Address/address.zig");

/// Mainnet block at which the DAO irregular state change applies.
pub const MAINNET_DAO_BLOCK: u64 = 1_920_000;

/// Number of consecutive blocks, starting at `MAINNET_DAO_BLOCK`, whose
/// `extraData` must equal `DAO_EXTRA_DATA` (1_920_000..1_920_009).
pub const DAO_EXTRA_RANGE: u64 = 10;

/// Required header `extraData` for the DAO extra-data blocks.
pub const DAO_EXTRA_DATA: []const u8 = "dao-hard-fork";

/// Number of accounts drained by the DAO hard fork.
pub const DRAIN_COUNT: usize = 116;

/// WithdrawDAO contract that receives every drained balance.
pub const REFUND_CONTRACT: Address = addr("bf4ed7b27f1d666546e30d74d50d173d20bca754");

/// Accounts drained at `MAINNET_DAO_BLOCK`, in go-ethereum `DAODrainList()` order.
pub const DRAIN_LIST: [DRAIN_COUNT]Address = blk: {
    // 116 addresses x 20 hex-decoded bytes exceeds the default comptime quota
    @setEvalBranchQuota(100_000);
    break :blk .{
        addr("d4fe7bc31cedb7bfb8a345f31e668033056b2728"),
        addr("b3fb0e5aba0e20e5c49d252dfd30e102b171a425"),
        addr("2c19c7f9ae8b751e37aeb2d93a699722395ae18f"),
        addr("ecd135fa4f61a655311e86238c92adcd779555d2"),
        addr("1975bd06d486162d5dc297798dfc41edd5d160a7"),
        addr("a3acf3a1e16b1d7c315e23510fdd7847b48234f6"),
        addr("319f70bab6845585f412ec7724b744fec6095c85"),
        addr("06706dd3f2c9abf0a21ddcc6941d9b86f0596936"),
        addr("5c8536898fbb74fc7445814902fd08422eac56d0"),
        addr("6966ab0d485353095148a2155858910e0965b6f9"),
        addr("779543a0491a837ca36ce8c635d6154e3c4911a6"),
        addr("2a5ed960395e2a49b1c758cef4aa15213cfd874c"),
        addr("5c6e67ccd5849c0d29219c4f95f1a7a93b3f5dc5"),
        addr("9c50426be05db97f5d64fc54bf89eff947f0a321"),
        addr("200450f06520bdd6c527622a273333384d870efb"),
        addr("be8539bfe837b67d1282b2b1d61c3f723966f049"),
        addr("6b0c4d41ba9ab8d8cfb5d379c69a612f2ced8ecb"),
        addr("f1385fb24aad0cd7432824085e42aff90886fef5"),
        addr("d1ac8b1ef1b69ff51d1d401a476e7e612414f091"),
        addr("8163e7fb499e90f8544ea62bbf80d21cd26d9efd"),
        addr("51e0ddd9998364a2eb38588679f0d2c42653e4a6"),
        addr("627a0a960c079c21c34f7612d5d230e01b4ad4c7"),
        addr("f0b1aa0eb660754448a7937c022e30aa692fe0c5"),
        addr("24c4d950dfd4dd1902bbed3508144a54542bba94"),
        addr("9f27daea7aca0aa0446220b98d028715e3bc803d"),
        addr("a5dc5acd6a7968a4554d89d65e59b7fd3bff0f90"),
        addr("d9aef3a1e38a39c16b31d1ace71bca8ef58d315b"),
        addr("63ed5a272de2f6d968408b4acb9024f4cc208ebf"),
        addr("6f6704e5a10332af6672e50b3d9754dc460dfa4d"),
        addr("77ca7b50b6cd7e2f3fa008e24ab793fd56cb15f6"),
        addr("492ea3bb0f3315521c31f273e565b868fc090f17"),
        addr("0ff30d6de14a8224aa97b78aea5388d1c51c1f00"),
        addr("9ea779f907f0b315b364b0cfc39a0fde5b02a416"),
        addr("ceaeb481747ca6c540a000c1f3641f8cef161fa7"),
        addr("cc34673c6c40e791051898567a1222daf90be287"),
        addr("579a80d909f346fbfb1189493f521d7f48d52238"),
        addr("e308bd1ac5fda103967359b2712dd89deffb7973"),
        addr("4cb31628079fb14e4bc3cd5e30c2f7489b00960c"),
        addr("ac1ecab32727358dba8962a0f3b261731aad9723"),
        addr("4fd6ace747f06ece9c49699c7cabc62d02211f75"),
        addr("440c59b325d2997a134c2c7c60a8c61611212bad"),
        addr("4486a3d68fac6967006d7a517b889fd3f98c102b"),
        addr("9c15b54878ba618f494b38f0ae7443db6af648ba"),
        addr("27b137a85656544b1ccb5a0f2e561a5703c6a68f"),
        addr("21c7fdb9ed8d291d79ffd82eb2c4356ec0d81241"),
        addr("23b75c2f6791eef49c69684db4c6c1f93bf49a50"),
        addr("1ca6abd14d30affe533b24d7a21bff4c2d5e1f3b"),
        addr("b9637156d330c0d605a791f1c31ba5890582fe1c"),
        addr("6131c42fa982e56929107413a9d526fd99405560"),
        addr("1591fc0f688c81fbeb17f5426a162a7024d430c2"),
        addr("542a9515200d14b68e934e9830d91645a980dd7a"),
        addr("c4bbd073882dd2add2424cf47d35213405b01324"),
        addr("782495b7b3355efb2833d56ecb34dc22ad7dfcc4"),
        addr("58b95c9a9d5d26825e70a82b6adb139d3fd829eb"),
        addr("3ba4d81db016dc2890c81f3acec2454bff5aada5"),
        addr("b52042c8ca3f8aa246fa79c3feaa3d959347c0ab"),
        addr("e4ae1efdfc53b73893af49113d8694a057b9c0d1"),
        addr("3c02a7bc0391e86d91b7d144e61c2c01a25a79c5"),
        addr("0737a6b837f97f46ebade41b9bc3e1c509c85c53"),
        addr("97f43a37f595ab5dd318fb46e7a155eae057317a"),
        addr("52c5317c848ba20c7504cb2c8052abd1fde29d03"),
        addr("4863226780fe7c0356454236d3b1c8792785748d"),
        addr("5d2b2e6fcbe3b11d26b525e085ff818dae332479"),
        addr("5f9f3392e9f62f63b8eac0beb55541fc8627f42c"),
        addr("057b56736d32b86616a10f619859c6cd6f59092a"),
        addr("9aa008f65de0b923a2a4f02012ad034a5e2e2192"),
        addr("304a554a310c7e546dfe434669c62820b7d83490"),
        addr("914d1b8b43e92723e64fd0a06f5bdb8dd9b10c79"),
        addr("4deb0033bb26bc534b197e61d19e0733e5679784"),
        addr("07f5c1e1bc2c93e0402f23341973a0e043f7bf8a"),
        addr("35a051a0010aba705c9008d7a7eff6fb88f6ea7b"),
        addr("4fa802324e929786dbda3b8820dc7834e9134a2a"),
        addr("9da397b9e80755301a3b32173283a91c0ef6c87e"),
        addr("8d9edb3054ce5c5774a420ac37ebae0ac02343c6"),
        addr("0101f3be8ebb4bbd39a2e3b9a3639d4259832fd9"),
        addr("5dc28b15dffed94048d73806ce4b7a4612a1d48f"),
        addr("bcf899e6c7d9d5a215ab1e3444c86806fa854c76"),
        addr("12e626b0eebfe86a56d633b9864e389b45dcb260"),
        addr("a2f1ccba9395d7fcb155bba8bc92db9bafaeade7"),
        addr("ec8e57756626fdc07c63ad2eafbd28d08e7b0ca5"),
        addr("d164b088bd9108b60d0ca3751da4bceb207b0782"),
        addr("6231b6d0d5e77fe001c2a460bd9584fee60d409b"),
        addr("1cba23d343a983e9b5cfd19496b9a9701ada385f"),
        addr("a82f360a8d3455c5c41366975bde739c37bfeb8a"),
        addr("9fcd2deaff372a39cc679d5c5e4de7bafb0b1339"),
        addr("005f5cee7a43331d5a3d3eec71305925a62f34b6"),
        addr("0e0da70933f4c7849fc0d203f5d1d43b9ae4532d"),
        addr("d131637d5275fd1a68a3200f4ad25c71a2a9522e"),
        addr("bc07118b9ac290e4622f5e77a0853539789effbe"),
        addr("47e7aa56d6bdf3f36be34619660de61275420af8"),
        addr("acd87e28b0c9d1254e868b81cba4cc20d9a32225"),
        addr("adf80daec7ba8dcf15392f1ac611fff65d94f880"),
        addr("5524c55fb03cf21f549444ccbecb664d0acad706"),
        addr("40b803a9abce16f50f36a77ba41180eb90023925"),
        addr("fe24cdd8648121a43a7c86d289be4dd2951ed49f"),
        addr("17802f43a0137c506ba92291391a8a8f207f487d"),
        addr("253488078a4edf4d6f42f113d1e62836a942cf1a"),
        addr("86af3e9626fce1957c82e88cbf04ddf3a2ed7915"),
        addr("b136707642a4ea12fb4bae820f03d2562ebff487"),
        addr("dbe9b615a3ae8709af8b93336ce9b477e4ac0940"),
        addr("f14c14075d6c4ed84b86798af0956deef67365b5"),
        addr("ca544e5c4687d109611d0f8f928b53a25af72448"),
        addr("aeeb8ff27288bdabc0fa5ebb731b6f409507516c"),
        addr("cbb9d3703e651b0d496cdefb8b92c25aeb2171f7"),
        addr("6d87578288b6cb5549d5076a207456a1f6a63dc0"),
        addr("b2c6f0dfbb716ac562e2d85d6cb2f8d5ee87603e"),
        addr("accc230e8a6e5be9160b8cdf2864dd2a001c28b6"),
        addr("2b3455ec7fedf16e646268bf88846bd7a2319bb2"),
        addr("4613f3bca5c44ea06337a9e439fbc6d42e501d0a"),
        addr("d343b217de44030afaa275f54d31a9317c7f441e"),
        addr("84ef4b2357079cd7a7c69fd7a37cd0609a679106"),
        addr("da2fef9e4a3230988ff17df2165440f37e8b1708"),
        addr("f4c64518ea10f995918a454158c6b61407ea345c"),
        addr("7602b46df5390e432ef1c307d4f2c9ff6d65cc97"),
        addr("bb9bc244d798123fde783fcc1c72d3bb8c189413"),
        addr("807640a13483f8ac783c557fcdf27be11ea4ac7a"),
    };
};

/// Return whether `block_number` on `chain_id` must carry `DAO_EXTRA_DATA`.
/// True only for Mainnet (`chain_id == 1`) blocks 1_920_000 through 1_920_009.
pub fn isDaoExtraBlock(chain_id: u64, block_number: u64) bool {
    return chain_id == 1 and
        block_number >= MAINNET_DAO_BLOCK and
        block_number < MAINNET_DAO_BLOCK + DAO_EXTRA_RANGE;
}

fn addr(comptime hex: *const [40]u8) Address {
    comptime {
        var bytes: [20]u8 = undefined;
        _ = std.fmt.hexToBytes(&bytes, hex) catch @compileError("invalid DAO address: " ++ hex);
        return .{ .bytes = bytes };
    }
}

test "Dao - fork block, extra-data range, and extra data match go-ethereum" {
    try std.testing.expectEqual(@as(u64, 1_920_000), MAINNET_DAO_BLOCK);
    try std.testing.expectEqual(@as(u64, 10), DAO_EXTRA_RANGE);
    try std.testing.expectEqualSlices(u8, "dao-hard-fork", DAO_EXTRA_DATA);
    // DAOForkBlockExtra = 0x64616f2d686172642d666f726b
    try std.testing.expectEqualSlices(
        u8,
        &.{ 0x64, 0x61, 0x6f, 0x2d, 0x68, 0x61, 0x72, 0x64, 0x2d, 0x66, 0x6f, 0x72, 0x6b },
        DAO_EXTRA_DATA,
    );
}

test "Dao - REFUND_CONTRACT is the WithdrawDAO address" {
    const expected = try Address.fromHex("0xbf4ed7b27f1d666546e30d74d50d173d20bca754");
    try std.testing.expectEqualSlices(u8, &expected.bytes, &REFUND_CONTRACT.bytes);
}

test "Dao - DRAIN_LIST has 116 distinct 20-byte addresses" {
    try std.testing.expectEqual(@as(usize, 116), DRAIN_LIST.len);
    try std.testing.expectEqual(@as(usize, 20), @sizeOf(@TypeOf(DRAIN_LIST[0].bytes)));

    var seen = std.AutoHashMap([20]u8, void).init(std.testing.allocator);
    defer seen.deinit();
    for (DRAIN_LIST) |address| {
        const gop = try seen.getOrPut(address.bytes);
        try std.testing.expect(!gop.found_existing);
        try std.testing.expect(!std.mem.eql(u8, &address.bytes, &Address.ZERO_ADDRESS.bytes));
    }
    try std.testing.expectEqual(@as(usize, 116), seen.count());
}

test "Dao - DRAIN_LIST order: first child DAO pair, then TheDAO and ExtraBalance last" {
    const first = try Address.fromHex("0xd4fe7bc31cedb7bfb8a345f31e668033056b2728");
    const second = try Address.fromHex("0xb3fb0e5aba0e20e5c49d252dfd30e102b171a425");
    const the_dao = try Address.fromHex("0xbb9bc244d798123fde783fcc1c72d3bb8c189413");
    const extra_balance = try Address.fromHex("0x807640a13483f8ac783c557fcdf27be11ea4ac7a");

    try std.testing.expectEqualSlices(u8, &first.bytes, &DRAIN_LIST[0].bytes);
    try std.testing.expectEqualSlices(u8, &second.bytes, &DRAIN_LIST[1].bytes);
    try std.testing.expectEqualSlices(u8, &the_dao.bytes, &DRAIN_LIST[114].bytes);
    try std.testing.expectEqualSlices(u8, &extra_balance.bytes, &DRAIN_LIST[115].bytes);
}

test "Dao - DRAIN_LIST excludes REFUND_CONTRACT" {
    for (DRAIN_LIST) |address| {
        try std.testing.expect(!std.mem.eql(u8, &address.bytes, &REFUND_CONTRACT.bytes));
    }
}

test "Dao - DRAIN_LIST digest matches the go-ethereum list" {
    // SHA-256 over the 116 raw 20-byte addresses in order, computed from
    // go-ethereum v1.17.10 params/dao.go and execution-specs dao.py.
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    for (DRAIN_LIST) |address| hasher.update(&address.bytes);
    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    var expected: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected, "2c76205625dc5539c7e34e09a23ca7ca4a518405a9529cd314f6cab2bceb2dd5");
    try std.testing.expectEqualSlices(u8, &expected, &digest);
}

test "Dao - isDaoExtraBlock covers exactly mainnet 1_920_000..1_920_009" {
    try std.testing.expect(!isDaoExtraBlock(1, 0));
    try std.testing.expect(!isDaoExtraBlock(1, 1_919_999));
    try std.testing.expect(isDaoExtraBlock(1, 1_920_000));
    try std.testing.expect(isDaoExtraBlock(1, 1_920_005));
    try std.testing.expect(isDaoExtraBlock(1, 1_920_009));
    try std.testing.expect(!isDaoExtraBlock(1, 1_920_010));
    try std.testing.expect(!isDaoExtraBlock(1, std.math.maxInt(u64)));

    // Other chains never have DAO extra-data blocks
    try std.testing.expect(!isDaoExtraBlock(0, 1_920_000));
    try std.testing.expect(!isDaoExtraBlock(61, 1_920_000));
    try std.testing.expect(!isDaoExtraBlock(11155111, 1_920_005));
}
