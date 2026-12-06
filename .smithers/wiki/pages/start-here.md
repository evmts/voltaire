---
title: "Start Here"
tags: [voltaire, overview, onboarding, smithers]
kind: current
owner: evmts
---

# Start Here

Voltaire (`evmts/voltaire`) is the high-performance Ethereum primitives and cryptography foundation of the Tevm ecosystem. Core primitives and cryptographic routines are authored in Zig (`@tevm/zig`) and mirrored into tree-shakeable TypeScript (`@tevm/voltaire`) with Pure TS, WebAssembly, Bun Native FFI, and a C99 ABI (`primitives.h` / `libprimitives_c`).

## Repository Map

```text
evmts/voltaire
├── packages/voltaire-zig/   Zig 0.17.1 core, crypto, EVM, C ABI, optional Rust wrappers
├── packages/voltaire-ts/    @tevm/voltaire TS/WASM/Native SDK + Mintlify docs
├── formal/                  Lean 4 formal proofs (VoltaireFormal.lean, 43 theorems, 0 sorry)
├── apps/playground/         Interactive browser playground (playground.tevm.sh)
├── .agents/uphill/          Lighthouse-style continuous quality & footprint metrics
└── .smithers/               Smithers engineering/CI factory, flows, wiki, mythical history
```

## Foundation of the Tevm Ethereum Stack

| Layer | Project | Role |
| --- | --- | --- |
| Primitives & Crypto | **Voltaire** (`https://voltaire.tevm.sh`, `evmts/voltaire`) | Ethereum primitives (`Address`, `Hash`, `U256`, RLP, ABI, SSZ) and native cryptography in Zig, TypeScript, and C99 ABI |
| EVM Engines | [Guillotine](https://guillotine.tevm.sh) (`evmts/guillotine`) | High-performance Zig `0.17.1` EVM (3-tier adaptive execution, native JIT, Block-STM, L2/multi-chain) |
| | [guillotine-mini](https://mini.tevm.sh) (`evmts/guillotine-mini`) | Minimal, spec-first Zig reference EVM (Frontier–Osaka + Bogotá EIP-8141, compact WASM ABI, Lean 4 oracle) |
| Nodes & Plugins | [ZEVM](https://zevm.sh) (`evmts/zevm`) | Embeddable Zig Ethereum execution and light-client node (`Voltaire` + `Guillotine`, `flat_lsm`, JSON-RPC, Engine API, MCP) |
| | [`ape-zevm`](https://github.com/evmts/ape-zevm) (`evmts/ape-zevm`) | ApeWorX Python plugin for ZEVM |
| | [Tevm](https://tevm.sh) (`evmts/tevm`) | TypeScript Ethereum node and developer toolkit for Browser, Bun, Deno, and Node.js |
| | [`tevm-effect`](https://github.com/evmts/tevm-effect) (`evmts/tevm-effect`) | Effect-native Tevm interface over ZEVM and Voltaire |
| Apps & Frameworks | [Stax](https://stack.tevm.sh) (`evmts/stax`) | Local-first, agentic full-stack Ethereum framework, Simulator Studio, and trustless wallet browser |
| | [Tevm Games](https://games.tevm.sh) (`evmts/tevm-games`) | Local-first browser arcade with Zig/WASM games and verifiable state channels on Base |
| Benchmarks | [`benchmark-methodology`](https://github.com/evmts/benchmark-methodology) · [`evm-client-benchmarks`](https://github.com/evmts/evm-client-benchmarks) | Cross-client Ethereum execution benchmarks ([benchmarks.tevm.sh](https://benchmarks.tevm.sh)) |

[Smithers](https://smithers.sh) (`[[factory-and-mcp]]`) is engineering/CI tooling used by maintainers to test, cache, and audit these repositories—not an Ethereum runtime dependency.

## Reading Order

- Architecture and Zig/TS mirror layout: [[architecture]]
- Branded Uint8Array primitives, ABI, RLP, transactions: [[primitives]]
- Audited native cryptography and constant-time guarantees: [[cryptography]]
- EVM precompiles, state manager, fork backend, trie: [[evm-and-state]]
- WebAssembly, Bun FFI, Node-API, and C99 ABI bindings: [[wasm-and-ffi]]
- Backpressure Lighthouse audit report and Uphill rules: [[backpressure-and-audits]]
- Smithers Cloud factory, MCP server, and sandbox auth: [[factory-and-mcp]]
- Automated releases, changesets, docs, and playground deploys: [[release-and-publishing]]
- Clean architectural narrative and epic ledger: [[mythical-history]]

## Fast Local Commands

```sh
scripts/smthrs ci //.smithers:factory-check //.smithers:wiki-check //.smithers:factory-test
zig build && zig build test
pnpm --filter @tevm/voltaire run typecheck
pnpm --filter @tevm/voltaire run test:run
node scripts/audit-report.mjs
```
