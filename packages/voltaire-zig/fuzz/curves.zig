//! Curve constants for algebraic invariants. Generator encodings match the
//! EIP-197 / EIP-2537 vectors in `src/evm/precompiles/vectors/`.

const std = @import("std");

fn hex(comptime s: []const u8) [s.len / 2]u8 {
    @setEvalBranchQuota(100_000);
    var out: [s.len / 2]u8 = undefined;
    _ = std.fmt.hexToBytes(&out, s) catch unreachable;
    return out;
}

// ---------------------------------------------------------------- BN254 ----

/// BN254 base field modulus.
pub const bn_p: u256 = 21888242871839275222246405745257275088696311157297823662689037894645226208583;
/// BN254 scalar field order.
pub const bn_r: u256 = 21888242871839275222246405745257275088548364400416034343698204186575808495617;

/// G1 generator (1, 2), 64 bytes.
pub const bn_g1: [64]u8 = blk: {
    var g: [64]u8 = @splat(0);
    g[31] = 1;
    g[63] = 2;
    break :blk g;
};

/// G2 generator in EIP-197 order (x_im, x_re, y_im, y_re), 128 bytes.
pub const bn_g2: [128]u8 = hex(
    "198e9393920d483a7260bfb731fb5d25f1aa493335a9e71297e485b7aef312c2" ++
        "1800deef121f1e76426a00665e5c4479674322d4f75edadd46debd5cd992f6ed" ++
        "090689d0585ff075ec9e99ad690c3395bc4b313370b38ef355acdadcd122975b" ++
        "12c85ea5db8c6deb4aab71808dcb408fe3d1e7690c43d37b4ce6cc0166fa7daa",
);

/// Negate a BN254 G1 point in place (x, y) -> (x, p - y); infinity stays.
pub fn bnNegG1(point: *[64]u8) void {
    const y = std.mem.readInt(u256, point[32..64], .big);
    if (y == 0) return;
    std.mem.writeInt(u256, point[32..64], bn_p - y, .big);
}

// ------------------------------------------------------------ BLS12-381 ----

/// BLS12-381 base field modulus (381 bits).
pub const bls_p: u384 = 0x1a0111ea397fe69a4b1ba7b6434bacd764774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaab;

/// G1 generator, EIP-2537 encoding (two 64-byte padded Fp), 128 bytes.
pub const bls_g1: [128]u8 = hex(
    "0000000000000000000000000000000017f1d3a73197d7942695638c4fa9ac0fc3688c4f9774b905a14e3a3f171bac586c55e83ff97a1aeffb3af00adb22c6bb" ++
        "0000000000000000000000000000000008b3f481e3aaa0f1a09e30ed741d8ae4fcf5e095d5d00af600db18cb2c04b3edd03cc744a2888ae40caa232946c5e7e1",
);

/// G2 generator, EIP-2537 encoding (x.c0, x.c1, y.c0, y.c1), 256 bytes.
pub const bls_g2: [256]u8 = hex(
    "00000000000000000000000000000000024aa2b2f08f0a91260805272dc51051c6e47ad4fa403b02b4510b647ae3d1770bac0326a805bbefd48056c8c121bdb8" ++
        "0000000000000000000000000000000013e02b6052719f607dacd3a088274f65596bd0d09920b61ab5da61bbdc7f5049334cf11213945d57e5ac7d055d042b7e" ++
        "000000000000000000000000000000000ce5d527727d6e118cc9cdc6da2e351aadfd9baa8cbdd3a76d429a695160d12c923ac9cc3baca289e193548608b82801" ++
        "000000000000000000000000000000000606c4a02ea734cc32acd2b02bc28b99cb3e287e85a763af267492ab572e99ab3f370d275cec1da1aaa9075ff05f79be",
);

/// Negate one 64-byte padded Fp element in place: v -> p - v (0 stays 0).
pub fn blsNegFp(elem: *[64]u8) void {
    const v = std.mem.readInt(u384, elem[16..64], .big);
    if (v == 0) return;
    std.mem.writeInt(u384, elem[16..64], bls_p - v, .big);
}

/// Negate an EIP-2537 G1 point (negate y).
pub fn blsNegG1(point: *[128]u8) void {
    blsNegFp(point[64..128]);
}

/// Negate an EIP-2537 G2 point (negate both y limbs).
pub fn blsNegG2(point: *[256]u8) void {
    blsNegFp(point[128..192]);
    blsNegFp(point[192..256]);
}

/// Byte vector that is all zero (point at infinity in every encoding here).
pub fn isZero(bytes: []const u8) bool {
    for (bytes) |b| if (b != 0) return false;
    return true;
}
