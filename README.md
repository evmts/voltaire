# Voltaire

**Type-safe Ethereum primitives, cryptography, and EVM execution — written in Zig and TypeScript, with a C ABI for any language.**

[![npm version](https://img.shields.io/npm/v/@tevm/voltaire.svg)](https://www.npmjs.com/package/@tevm/voltaire) [![Zig 0.17.1](https://img.shields.io/badge/zig-0.17.1-orange.svg)](https://github.com/evmts/voltaire) [![CI status](https://img.shields.io/github/actions/workflow/status/evmts/voltaire/ci.yml?label=CI)](https://github.com/evmts/voltaire/actions/workflows/ci.yml) [![MIT License](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/evmts/voltaire/blob/main/LICENSE)

[**Docs**](https://voltaire.tevm.sh) · [**Live Playground**](https://playground.tevm.sh) · [**Benchmarks**](https://voltaire.tevm.sh/benchmarks) · [**Spec Compliance**](https://voltaire.tevm.sh/spec-compliance) · [**C FFI Recipes**](https://github.com/evmts/voltaire/blob/main/docs/C_FFI_RECIPES.md) · [**Engineering Wiki**](https://smithers.sh/evmts/voltaire/-/wiki)

## Architecture

Voltaire is the **Primitives & Crypto foundation of the [Tevm](https://tevm.sh) Ethereum stack**. It implements Ethereum primitives (`Address`, `Hash`, `U256`, RLP, ABI, SSZ), native cryptography (including FIPS-204 `ML-DSA`, FIPS-203 `ML-KEM`, `LeanSphincs` V2, and high-level Zig `aes_gcm`), and precompiles once in **Zig 0.17.1** (with `blst`, `c-kzg-4844`, and optional `arkworks`), then compiles to **WebAssembly** and exports a stable **C99 ABI** (`primitives.h` / `libprimitives_c`) consumed across Zig, TypeScript, Bun Native FFI, and any language with a C FFI.

| Layer | Source / Output | Consumers |
| --- | --- | --- |
| **Core** | `packages/voltaire-zig` (Zig 0.17.1 + `blst` / `c-kzg-4844`, optional `-Dwith-rust=true`) | `@tevm/zig`, [Guillotine](https://guillotine.tevm.sh), [guillotine-mini](https://mini.tevm.sh), [ZEVM](https://zevm.sh) |
| **WebAssembly** | `primitives.wasm` + per-module `crypto/*.wasm` | `@tevm/voltaire/wasm` (Browser, Node, Bun, Deno), [Tevm](https://tevm.sh), [Tevm Games](https://games.tevm.sh) |
| **C99 ABI** | `zig-out/include/primitives.h` + `libprimitives_c.{so,dylib,a}` | `@tevm/voltaire/native` (Bun FFI), [`tevm-effect`](https://github.com/evmts/tevm-effect), and C / C++ / Rust / Go / Python / Swift |

## Published Packages

| Package | Directory | Description |
| --- | --- | --- |
| `@tevm/voltaire` | [`packages/voltaire-ts`](./packages/voltaire-ts) | Branded TypeScript primitives, cryptography, and EVM; Pure TS, WASM, and Bun Native FFI entrypoints |
| `@tevm/zig` | [`packages/voltaire-zig`](./packages/voltaire-zig) | Core Zig 0.17 primitives, cryptography, precompiles, WASM reactor binaries, and C ABI |

## Quick Start (TypeScript)

```bash
pnpm add @tevm/voltaire
```

```typescript
import { Address, Wei } from '@tevm/voltaire';
import { Abi } from '@tevm/voltaire/Abi';
import { Keccak256 } from '@tevm/voltaire/Keccak256';

// Branded 20-byte Uint8Array — validated once at construction
const to = Address('0xd8da6bf26964af9d7eed9e03e53415d37aa96045');
Address.toChecksummed(to); // "0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045"

// Compile-time denomination safety (Wei ≠ Gwei ≠ Ether)
const amount = Wei(1_000_000_000_000_000_000n);
Wei.toEther(amount); // "1"

// Selectors and ABI encoding
const selector = Keccak256.selector('transfer(address,uint256)');
const erc20 = Abi([
  {
    type: 'function',
    name: 'transfer',
    stateMutability: 'nonpayable',
    inputs: [
      { type: 'address', name: 'to' },
      { type: 'uint256', name: 'amount' },
    ],
    outputs: [{ type: 'bool' }],
  },
] as const);

const calldata = erc20.encode('transfer', [to.toHex(), amount]);
```

The [quick start test](packages/voltaire-ts/docs/readme.test.ts) runs this example and checks its values and calldata.

Swap backends with a single synchronous import change (no `await` boilerplate in Node/Bun; call `await initWasm()` once in browsers):

```typescript
import { Keccak256, Secp256k1 } from '@tevm/voltaire/wasm';   // Zig WASM (337 kB raw / 117 kB gz; 3.1 kB keccak256.wasm)
import { Keccak256, Secp256k1 } from '@tevm/voltaire/native'; // Sync Zig Native FFI (13 crypto modules)
```

## Quick Start (Zig 0.17.1 — Zero Rust Required)

```bash
zig fetch --save git+https://github.com/evmts/voltaire
```

The Zig core compiles out of the box with **only Zig 0.17.1** (pure-Zig BN254 + `blst` + `c-kzg-4844` + ARMv8.2/portable Keccak). Optional Rust `arkworks` / `keccak-asm` wrappers remain available via `-Dwith-rust=true`.

## Post-Quantum Cryptography & Hegotá (EIP-8141)

Voltaire ships production post-quantum cryptography and `Hardfork.BOGOTA` (`EIP-8141`, `EIP-8250`, `EIP-8288`) across both TypeScript (`@tevm/voltaire`) and Zig (`packages/voltaire-zig`):

- **FIPS-204 `ML-DSA` (`44`, `65`, `87`)** & **FIPS-203 `ML-KEM` (`512`, `768`, `1024`)**
- **Keccak-256 `LeanSphincs` V2 (`128f` / `128s`)** — 128-bit stateless hash-based signatures, byte-identical between Zig and TypeScript
- **`FrameTransaction` & `Eip8288Claim`** — EIP-8141 Type `0x06` RLP serialization, EIP-8250 keyed nonces, and canonical `VERIFY`-masked signing hashes

See [**Post-Quantum Cryptography Docs**](packages/voltaire-ts/docs/crypto/post-quantum/index.mdx).

## C FFI Recipes (C, C++, Rust, Go, Python, Swift)

Download a prebuilt release tarball (`libprimitives_c`, `primitives.h`, `voltaire.pc`) from GitHub Releases or build from source:

```bash
git submodule update --init --recursive packages/voltaire-zig/lib/libwally-core
zig build -Dwith-c-api=true -Doptimize=ReleaseFast
# Produces zig-out/include/primitives.h and zig-out/lib/libprimitives_c.{so,dylib,a}
```

See [**`docs/C_FFI_RECIPES.md`**](./docs/C_FFI_RECIPES.md) for copy-paste build, linking, `pkg-config`, and binding recipes in **C/C++, Rust, Go (CGO), Python (`ctypes`), and Swift (SwiftPM)**.

## AI Agent Integration

Connect the hosted MCP server, Context7 docs index (`context7.json`), or Voltaire skills:

```bash
# Docs search over MCP (read-only)
claude mcp add --transport http voltaire https://voltaire.tevm.sh/mcp

# Agent skills for Claude Code, Codex, Cursor and others, from github.com/evmts/skills
npx skills add evmts/skills --skill voltaire          # @tevm/voltaire
npx skills add evmts/skills --skill voltaire-effect   # voltaire-effect
```

The docs site serves a short entry skill at [`voltaire.tevm.sh/skill.md`](https://voltaire.tevm.sh/skill.md), which `npx skills add https://voltaire.tevm.sh` installs. Its source is [`packages/voltaire-ts/docs/skill.md`](./packages/voltaire-ts/docs/skill.md), and [`docs/skill.test.ts`](./packages/voltaire-ts/docs/skill.test.ts) runs its examples against the source.

Machine-readable indexes: [`voltaire.tevm.sh/llms.txt`](https://voltaire.tevm.sh/llms.txt) · [`voltaire.tevm.sh/llms-full.txt`](https://voltaire.tevm.sh/llms-full.txt).

## Verification, Formal Proofs, Fuzzing & Benchmarks

Voltaire maintains six-pillar quality verification across Zig, TypeScript, WASM, C99 ABI, and Lean 4:

| Pillar | Commands | Coverage |
| --- | --- | --- |
| **Documentation** | [AGENTS.md](./AGENTS.md) · [CLAUDE.md](./CLAUDE.md) · [CONTRIBUTING.md](./CONTRIBUTING.md) · [C FFI Recipes](./docs/C_FFI_RECIPES.md) | Guides, Mintlify docs + `llms.txt`, link hygiene audited by Uphill |
| **Unit & Integration Tests** | `zig build && zig build test`<br>`pnpm --filter @tevm/voltaire run test:run` | Zig primitives/crypto/precompiles/state-manager/blockchain + Vitest TS & WASM suites |
| **Formal Verification** | `pnpm run formal:verify` (`lake --dir formal build`) | [`formal/VoltaireFormal.lean`](./formal/VoltaireFormal.lean) (`43` Lean 4 theorems, 0 `sorry`, 0 custom axioms): 21-fork `Hardfork` total-order/bijection, ERC-165/ERC-20/ERC-1155 ABI word-padding & offset invariants, RLP length-prefix injectivity |
| **Fuzz Testing** | `zig build fuzz` (`zig build fuzz --fuzz`)<br>`pnpm run test:fuzz` | Zig `std.testing.fuzz` corpora (`Rlp`, `Hardfork`, `Hex`, `Address`, `HDWallet`) + Vitest adversarial fuzzers (`Rlp`, `Abi`, `Signature`, `Bytecode`, `standards`) |
| **Benchmarks** | `pnpm run bench` (`pnpm run bench:smoke`)<br>`zig build bench -Dwith-benches=true` | Multi-workload Bun suite (`scripts/run-benchmarks.ts`: warmup, median/p99, ops/sec vs viem/ox/ethers) + Zig `zbench` |
| **CI, Linting & Tooling** | `zig fmt --check build.zig packages/voltaire-zig/src packages/voltaire-zig/lib packages/voltaire-zig/examples`<br>`pnpm --filter @tevm/voltaire run typecheck && pnpm -r run lint:check`<br>`scripts/smthrs ci //.smithers:factory-check //.smithers:home-check //.smithers:wiki-check //.smithers:mythical-check //.smithers:factory-test`<br>`node scripts/audit-report.mjs --strict` | Strict formatting, Biome + TypeScript checks, Uphill audit, and maintainer CI/caching via [Smithers](https://smithers.sh) (engineering tooling only; never required to use Voltaire) |

## Tevm Ecosystem

Voltaire is the foundation layer of the **Tevm** Ethereum stack—every engine, node, toolkit, and app below builds on Voltaire primitives and cryptography:

| Layer | Project | Role |
| --- | --- | --- |
| **Primitives & Crypto** | **Voltaire** ([voltaire.tevm.sh](https://voltaire.tevm.sh), `evmts/voltaire`) | Ethereum primitives (`Address`, `Hash`, `U256`, RLP, ABI, SSZ) and native cryptography in Zig, TypeScript, and C ABI |
| **EVM Engines** | [Guillotine](https://guillotine.tevm.sh) (`evmts/guillotine`) | High-performance Zig `0.17.1` EVM (3-tier adaptive execution, native JIT, Block-STM, L2/multi-chain, C/EVMC/Node-API/Bun) |
| | [guillotine-mini](https://mini.tevm.sh) (`evmts/guillotine-mini`) | Minimal, spec-first Zig reference EVM (Frontier–Osaka + Glamsterdam + Bogotá EIP-8141, compact WASM ABI, Lean 4 oracle) |
| **Nodes & Plugins** | [ZEVM](https://zevm.sh) (`evmts/zevm`) | Embeddable Zig Ethereum execution and light-client node (`Voltaire` + `Guillotine`, `flat_lsm`, JSON-RPC, Engine API, shadow-diff, MCP) |
| | [`ape-zevm`](https://github.com/evmts/ape-zevm) (`evmts/ape-zevm`) | ApeWorX Python plugin for ZEVM |
| | [Tevm](https://tevm.sh) (`evmts/tevm`) | TypeScript Ethereum node and developer toolkit for Browser, Bun, Deno, and Node.js |
| | [`tevm-effect`](https://github.com/evmts/tevm-effect) (`evmts/tevm-effect`) | Effect-native Tevm interface over ZEVM and Voltaire |
| **Apps & Frameworks** | [Stax](https://stack.tevm.sh) (`evmts/stax`) | Local-first, agentic full-stack Ethereum framework, Simulator Studio, and trustless wallet browser |
| | [Tevm Games](https://games.tevm.sh) (`evmts/tevm-games`) | Local-first browser arcade with Zig/WASM games and verifiable state channels on Base |
| **Benchmarks** | [`benchmark-methodology`](https://github.com/evmts/benchmark-methodology) · [`evm-client-benchmarks`](https://github.com/evmts/evm-client-benchmarks) | Cross-client Ethereum execution benchmarks ([benchmarks.tevm.sh](https://benchmarks.tevm.sh)) |

## Dependencies

- **TypeScript:** `@noble/curves`, `@noble/hashes`, `@noble/ciphers`, `@noble/post-quantum`, `@scure/bip32`, `@scure/bip39`, `@adraffy/ens-normalize`, `abitype` (optional peer) — zero `ox`, zero `@tevm/chains`, zero UI deps
- **Native / WASM (default, zero Rust):** `blst`, `c-kzg-4844` (plus optional `-Dwith-rust=true` for `ark-bn254` / `ark-bls12-381` / `keccak-asm`)

## Links

- [Documentation](https://voltaire.tevm.sh/) · [Playground](https://playground.tevm.sh/) · [NPM (`@tevm/voltaire`)](https://www.npmjs.com/package/@tevm/voltaire) · [NPM (`@tevm/zig`)](https://www.npmjs.com/package/@tevm/zig)
- [Telegram](https://t.me/+ANThR9bHDLAwMjUx) · [Twitter](https://twitter.com/tevmtools)

MIT License — see [LICENSE](./LICENSE).
