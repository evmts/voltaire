const std = @import("std");
const zbench = @import("zbench");
const primitives = @import("primitives");
const Address = primitives.Address;

// Benchmark: Address.fromHex
fn benchFromHex(allocator: std.mem.Allocator) void {
    const addr_hex = "0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0";
    const addr = Address.fromHex(addr_hex) catch unreachable;
    std.mem.doNotOptimizeAway(addr);
    _ = allocator;
}

// Benchmark: Address.toHex
fn benchToHex(allocator: std.mem.Allocator) void {
    const addr = Address{ .bytes = @as([20]u8, @splat(0x74)) };
    const hex = Address.toHex(addr);
    std.mem.doNotOptimizeAway(hex);
    _ = allocator;
}

// Benchmark: Address.toChecksummed (EIP-55)
fn benchToChecksummed(allocator: std.mem.Allocator) void {
    const addr = Address{ .bytes = @as([20]u8, @splat(0x74)) };
    const checksum = Address.toChecksummed(addr);
    std.mem.doNotOptimizeAway(checksum);
    _ = allocator;
}

// Benchmark: Address.fromPublicKey
fn benchFromPublicKey(allocator: std.mem.Allocator) void {
    const pubkey_x: u256 = 0x79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798;
    const pubkey_y: u256 = 0x483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8;
    const addr = Address.fromPublicKey(pubkey_x, pubkey_y);
    std.mem.doNotOptimizeAway(addr);
    _ = allocator;
}

// Benchmark: Address.calculateCreateAddress (CREATE opcode)
fn benchCalculateCreate(allocator: std.mem.Allocator) void {
    const deployer = Address{ .bytes = @as([20]u8, @splat(0x12)) };
    const nonce: u64 = 42;
    const addr = Address.calculateCreateAddress(allocator, deployer, nonce) catch unreachable;
    std.mem.doNotOptimizeAway(addr);
}

// Benchmark: Address.getCreate2Address (CREATE2 opcode, pre-hashed init code)
fn benchCalculateCreate2(allocator: std.mem.Allocator) void {
    const deployer = Address{ .bytes = @as([20]u8, @splat(0x12)) };
    const salt = @as([32]u8, @splat(0xab));
    const init_code_hash = @as([32]u8, @splat(0xcd));
    const addr = Address.getCreate2Address(deployer, salt, init_code_hash);
    std.mem.doNotOptimizeAway(addr);
    _ = allocator;
}

// Benchmark: Address.toU256
fn benchToU256(allocator: std.mem.Allocator) void {
    const addr = Address{ .bytes = @as([20]u8, @splat(0x74)) };
    const value = Address.toU256(addr);
    std.mem.doNotOptimizeAway(value);
    _ = allocator;
}

// Benchmark: Address.fromU256
fn benchFromU256(allocator: std.mem.Allocator) void {
    const value: u256 = 0x742d35Cc6634C0532925a3b844Bc9e7595f0bEb0;
    const addr = Address.fromU256(value);
    std.mem.doNotOptimizeAway(addr);
    _ = allocator;
}

// Benchmark: Address.equals
fn benchEquals(allocator: std.mem.Allocator) void {
    const addr1 = Address{ .bytes = @as([20]u8, @splat(0x74)) };
    const addr2 = Address{ .bytes = @as([20]u8, @splat(0x74)) };
    const result = Address.equals(addr1, addr2);
    std.mem.doNotOptimizeAway(result);
    _ = allocator;
}

// Benchmark: Address.isZero
fn benchIsZero(allocator: std.mem.Allocator) void {
    const addr = Address.ZERO;
    const result = Address.isZero(addr);
    std.mem.doNotOptimizeAway(result);
    _ = allocator;
}

pub fn main(init: std.process.Init) !void {
    const stdout = std.Io.File.stdout();
    var bench = zbench.Benchmark.init(init.gpa, .{});
    defer bench.deinit();

    try bench.add("Address.fromHex", benchFromHex, .{});
    try bench.add("Address.toHex", benchToHex, .{});
    try bench.add("Address.toChecksummed (EIP-55)", benchToChecksummed, .{});
    try bench.add("Address.fromPublicKey", benchFromPublicKey, .{});
    try bench.add("Address.calculateCreate", benchCalculateCreate, .{});
    try bench.add("Address.calculateCreate2", benchCalculateCreate2, .{});
    try bench.add("Address.toU256", benchToU256, .{});
    try bench.add("Address.fromU256", benchFromU256, .{});
    try bench.add("Address.equals", benchEquals, .{});
    try bench.add("Address.isZero", benchIsZero, .{});

    try stdout.writeStreamingAll(init.io, "\n");
    try bench.run(init.io, stdout);
}
