# Voltaire (Zig)

Core Ethereum primitives, cryptography, precompiles, and execution components written in Zig 0.17.

Voltaire's Zig core (published to npm as `@tevm/zig`) serves both as a standalone Zig package and as the native/WASM/C ABI foundation for `@tevm/voltaire` and external C FFI consumers (see [C FFI Recipes](../../docs/C_FFI_RECIPES.md)). Every type has an explicit byte layout, explicit allocator ownership, and compile-time validation where inputs are static.

## Architecture

```mermaid
flowchart LR
    Core["Zig Core\n(primitives, crypto, precompiles,\nstate-manager, blockchain, jsonrpc,\nprovider, block)"]
    Deps["Native Crypto Backends\n(blst, c-kzg-4844, optional Rust crypto_wrappers)"]

    Deps --> Core

    Core --> NativeLib["Native Static / Shared Lib\n(libprimitives_c.a/.so/.dylib,\nlibvoltaire_state_manager,\nlibvoltaire_blockchain)"]
    Core --> Wasm["WASM Reactor Modules\n(wasm32-wasi: primitives.wasm,\nstate-manager.wasm, blockchain.wasm)"]
    Core --> ZigPkg["Zig Package Modules\n(@import primitives / crypto / precompiles)"]

    NativeLib --> CApi["C FFI Boundary\n(src/c_api.zig -> primitives.h)"]
    CApi --> TS["TypeScript / Bun\n(@tevm/voltaire/native)"]
    CApi --> FFI["C / Rust / Go / Python / Swift\n(docs/C_FFI_RECIPES.md)"]
    Wasm --> TSWasm["TypeScript / Browser\n(@tevm/voltaire/wasm)"]
```

## Exported Zig Modules

`build.zig` exports nine modules (plus `*_wasm` variants for WASM builds) from the repository root (`build.zig.zon` package `.voltaire`, version `0.5.0`, `minimum_zig_version = "0.17.1"`):

| Module | Root Source | Contents |
| :--- | :--- | :--- |
| `primitives` | `packages/voltaire-zig/src/primitives/root.zig` | `Address`, `Hash`, `Bytes32`, `Hex`, `Rlp`, `AbiEncoding`, `Transaction`, `Bytecode`, `Opcode`, `Hardfork`, `Trie`, `Ssz`, `Uint`, `Denomination`, EIP-4844/7702 types |
| `crypto` | `packages/voltaire-zig/src/crypto/root.zig` | `Keccak256`, `Hash`, `HashUtils`, `Keccak256_Accel`, `keccak_asm`, `Crypto`, `secp256k1`, `bls12_381`, `bn254`, `bn254_arkworks`, `c_kzg`, `ModExp`, `Blake2`, `Ripemd160`, `Eip712`, `bip39`, `p256`, `ed25519`, `x25519`, `aes_gcm`, `chacha20_poly1305`, `ml_dsa`, `ml_kem`, `lean_sphincs` |
| `precompiles` | `packages/voltaire-zig/src/evm/precompiles/root.zig` | Hardfork-gated EVM precompiles `0x01`–`0x11` (Frontier through Prague) and `0x0100` (`P256VERIFY`, Osaka) |
| `state-manager` | `packages/voltaire-zig/src/state-manager/root.zig` | Account, storage, snapshot/revert, and fork state backend |
| `blockchain` | `packages/voltaire-zig/src/blockchain/root.zig` | Block store, canonical chain tracking, and reorg handling |
| `jsonrpc` | `packages/voltaire-zig/src/jsonrpc/root.zig` | Self-contained Ethereum JSON-RPC request/response types |
| `provider` | `packages/voltaire-zig/src/provider/root.zig` | JSON-RPC clients: `HttpProvider` (pooling, timeouts, retries), `WebSocketProvider` (subscriptions, reconnection) and the `Provider` interface they share |
| `block` | `packages/voltaire-zig/src/block/root.zig` | `BlockFetcher` and `BlockStream`: fetch blocks and receipts, backfill ranges, and watch the chain with reorg detection |
| `c_kzg` | `packages/voltaire-zig/lib/c-kzg-4844/bindings/zig/root.zig` | EIP-4844 KZG bindings over `c-kzg-4844` and `blst` |

## Prerequisites

- Zig `0.17.1` or newer (default builds require **zero Rust / Cargo** — pure-Zig BN254/Keccak plus C `blst` and `c-kzg-4844` compiled directly by Zig)
- Optional: Rust / `cargo` only if opting into `-Dwith-rust=true` (`arkworks` BN254 + `keccak-asm`)

## Installation (`zig fetch --save`)

Fetch Voltaire directly into your project's `build.zig.zon` with one command:

```bash
zig fetch --save https://github.com/evmts/voltaire/archive/refs/heads/main.tar.gz
```

This adds a `.voltaire` entry to `build.zig.zon` with its verified package hash:

```zig
.dependencies = .{
    .voltaire = .{
        .url = "https://github.com/evmts/voltaire/archive/refs/heads/main.tar.gz",
        .hash = "...", // populated by `zig fetch --save`
    },
},
```

Wire the modules in `build.zig`:

```zig
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const voltaire = b.dependency("voltaire", .{
        .target = target,
        .optimize = optimize,
    });

    const exe = b.addExecutable(.{
        .name = "eth-tool",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    exe.root_module.addImport("primitives", voltaire.module("primitives"));
    exe.root_module.addImport("crypto", voltaire.module("crypto"));
    exe.root_module.addImport("precompiles", voltaire.module("precompiles"));
    b.installArtifact(exe);
}
```

## Quick Start

Fixed-size values return by value with zero heap allocation. Functions that produce variable-length slices take an explicit `std.mem.Allocator`; the caller frees the returned slice.

```zig
const std = @import("std");
const primitives = @import("primitives");
const crypto = @import("crypto");

const Address = primitives.Address;
const Hash = primitives.Hash;
const Rlp = primitives.Rlp;

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Compile-time validated 20-byte address (zero runtime cost)
    const deployer = comptime Address.addressFromHex("0x742d35cc6634c0532925a3b844bc9e7595f51e3e".*);
    const checksum = Address.toChecksummed(deployer); // [42]u8 on stack

    // Stack-only Keccak-256 digest (32 bytes)
    const digest = Hash.keccak256("transfer(address,uint256)");
    const selector = crypto.Hash.selectorFromSignature("transfer(address,uint256)"); // [4]u8

    // Deterministic CREATE2 address with pre-hashed init code (zero allocation)
    const salt = @as([31]u8, @splat(0)) ++ [_]u8{0x01};
    const init_code_hash = Hash.keccak256(&[_]u8{ 0x60, 0x80, 0x60, 0x40, 0x52 });
    const deployed = Address.getCreate2Address(deployer, salt, init_code_hash);

    // Variable-length RLP encoding (caller owns returned buffer)
    const items = [_][]const u8{ "cat", "dog" };
    const encoded = try Rlp.encode(allocator, items[0..]);
    defer allocator.free(encoded);

    std.debug.print("Deployer: {s}\n", .{&checksum});
    std.debug.print("CREATE2:  {s}\n", .{&Address.toChecksummed(deployed)});
    std.debug.print("Selector: 0x{x:0>2}{x:0>2}{x:0>2}{x:0>2}\n", .{
        selector[0], selector[1], selector[2], selector[3],
    });
    std.debug.print("Digest:   {s}\n", .{&crypto.Hash.toHex(digest)});
    std.debug.print("RLP len:  {d} bytes\n", .{encoded.len});
}
```

## Token standards

The `primitives` module exports `ERC20`, `ERC165`, `ERC721` and `ERC1155`. Encoders write calldata into a caller-owned buffer and return only the initialized prefix. Supply a separate buffer from all input slices. Addresses are 20 bytes, matching `Address.bytes`, and integer amounts and token IDs use `u256`.

```zig
const primitives = @import("primitives");

pub fn transfer(out: []u8, recipient: [20]u8, amount: u256) ![]const u8 {
    return primitives.ERC20.encodeTransfer(out, recipient, amount);
}
```

A transfer needs 68 bytes. Short buffers return `error.BufferTooSmall` before writing. The ERC-721 safe transfer overload takes `null` for the three-argument form and a byte slice, even an empty one, for the four-argument form. ERC-1155 batch calls require equal-length arrays.

Result decoders expect canonical ABI output, including padding. Boolean results require a full zero or one word. An empty ERC-20 transfer result is an error. ERC-721 and ERC-1155 safe transfers return no data. A decoded URI or batch view borrows its input. Read batch elements with `len()` and `get(index)`, which returns null past the end.

Event decoders take all topics, including the signature, as a slice of 32-byte words and the separate raw data bytes. ERC-20 and ERC-721 share Transfer and Approval signature topics. The number of topics and the position of the value distinguish them.

From the repository root, run `zig test packages/voltaire-zig/src/primitives/Standards/root.zig` for the focused cases. After installing the workspace dependencies, run `node verify/diff/erc.mjs` to compare calldata against ethers. The two SMT models check dynamic tail capacity and array length arithmetic on 32-bit and 64-bit targets.

## Read from a node

`provider` and `block` take a `std.Io`, so the caller chooses threads or an event loop. Native targets only: they are not part of the WASM builds.

```zig
const provider = @import("provider");
const block = @import("block");

var http = try provider.HttpProvider.init(gpa, io, .{ .url = "https://eth.example.com" });
defer http.deinit();
const node = http.provider();

const balance = try node.getBalance(gpa, address, .latest); // u256

var stream = block.BlockStream.init(gpa, io, node);
var watch = stream.watch(.{ .include = .receipts });
defer watch.deinit();
while (true) {
    const event = try watch.next();
    defer event.deinit(gpa);
    switch (event) {
        .blocks => |batch| apply(batch.blocks),
        .reorg => |reorg| {
            revert(reorg.removed); // newest first
            apply(reorg.added); // oldest first
        },
    }
}
```

`Watch.next` returns `error.UnrecoverableReorg` when a reorg goes deeper than the blocks it remembers. Start again from a block you trust. A new watch remembers only its first block, so start a few blocks below the head if a reorg there matters. `next` returns a node failure after `max_failures` failed polls in a row, or at once before the first event or if the node lacks a method. Call it again to continue.

`HttpProvider` retries read requests. It sends a request that can change state, such as `eth_sendRawTransaction`, again only after HTTP 429.

## Build & Test Commands

Run from the repository root:

```bash
# Run all Zig test suites (zero Rust/Cargo required by default)
zig build test

# Run Zig fuzz corpora (`--fuzz` on Linux for coverage-guided fuzzing)
zig build fuzz

# Verify Lean 4 formal proofs (formal/VoltaireFormal.lean, 43 theorems)
pnpm run formal:verify

# Run all Zig test suites with optional Rust arkworks + keccak-asm wrappers
zig build test -Dwith-rust=true

# Run state-manager tests only
zig build test-state-manager

# Run runnable Zig examples
zig build example-address
zig build example-keccak256
zig build example-hex
zig build example-rlp
zig build example-abi
zig build example-transaction
zig build example-secp256k1
zig build example-eip712
zig build example-eip4844
zig build example-eip7702
zig build example-bls

# Build WASM reactor binaries (ReleaseSmall -> wasm/primitives.wasm, etc.)
zig build build-ts-wasm

# Build C API static/shared libraries and primitives.h
# (requires the libwally-core submodule: git submodule update --init packages/voltaire-zig/lib/libwally-core)
zig build -Dwith-c-api=true

# Regenerate C header from src/c_api.zig
zig build generate-header

# Run zBench benchmarks
zig build bench -Dwith-benches=true
```

## Allocator & Safety Invariants

1. **Zero-allocation fixed types**: `Address` (`struct { bytes: [20]u8 }`), `Hash` (`[32]u8`), `Selector` (`[4]u8`), `Address.toHex`/`toChecksummed` (`[42]u8`), `crypto.Hash.toHex` (`[66]u8`), `Hex.hexToBytesFixed`, `Hex.bytesToHexFixed`, and `Address.getCreate2Address` operate entirely on the stack.
2. **Explicit ownership**: Any function returning a slice (`[]u8`, `[]AbiValue`, `Rlp.Decoded`) takes an explicit `std.mem.Allocator` and transfers ownership to the caller.
3. **Zig 0.17 unmanaged collections & explicit `std.Io`**: Internal code uses unmanaged `std.ArrayList(T).empty` and passes `allocator` to `append`/`deinit`/`toOwnedSlice`; clock, randomness, and file APIs accept an explicit `io: std.Io`.
4. **Audit boundaries**: Functions prefixed with `unaudited_` in `crypto.Crypto` and `crypto.secp256k1` are custom recovery/signing implementations that have not undergone an independent security audit. Production systems requiring audited native curves should use `blst` (BLS12-381), `c-kzg-4844` (KZG), `bn254_arkworks` (BN254), or `libsecp256k1`.

## Tevm Ecosystem

Voltaire (`@tevm/zig`) is the Zig primitives and cryptography foundation consumed directly by [Guillotine](https://guillotine.tevm.sh), [guillotine-mini](https://mini.tevm.sh), [ZEVM](https://zevm.sh), [Tevm](https://tevm.sh), [`tevm-effect`](https://github.com/evmts/tevm-effect), [Stax](https://stack.tevm.sh), and [Tevm Games](https://games.tevm.sh).

## Documentation

- [Documentation Index](./docs/index.mdx)
- [Getting Started](./docs/getting-started.mdx)
- [Tutorial: Build Your First Ethereum CLI Tool in Zig](./docs/tutorials/first-ethereum-tool.mdx)
- [Architecture](./docs/dev/architecture.mdx)
- [Zig 0.17 Patterns](./docs/dev/zig-patterns.mdx)

## License

MIT
