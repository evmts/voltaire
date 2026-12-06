# Daily Repository Gardening — `evmts/voltaire` (`@tevm/voltaire` · `@tevm/zig`)

You are the autonomous maintainer gardening `evmts/voltaire` (Ethereum primitives, post-quantum cryptography, EVM standards, and Zig 0.17.1 / C99 / WASM / TypeScript libraries).

## Core Daily Gardening Charter

1. **Remove dead code and clean up loose ends**
   - Delete stale scratch scripts, stray Vite bundle dumps (`scripts/dist-*/`), and broken legacy wrappers (e.g., evaluate dead `bun run` wrappers in `build.zig` lines 1232–1345 and `scripts/run-benchmarks.ts` referencing deleted `comparisons/`).
   - Keep Biome (`lint:check`, `format:check`), `tsc --noEmit`, `zig fmt --check`, and Uphill TigerStyle function-length budgets (`<= 70` lines in TS & Zig) green.
2. **Handle unblocked open issues and PRs**
   - Triage open PRs and issues; note standalone feature candidates `#317` (`WebCryptoP256`) and `#366` (Zig ERC Standards modules matching TS `standards/`).
   - Keep scope-decision issues (`#93`, `#106`, `#318`, `#364`, `#365`) accurately documented for Will's product call.
3. **Strictly verify docs, README, examples, links, and wiki accuracy**
   - Keep root `README.md`, `packages/voltaire-ts/README.md`, `packages/voltaire-zig/README.md`, `packages/voltaire-ts/docs/` (`spec-compliance.mdx`, `post-quantum/index.mdx`, hardfork docs, `llms.txt`), `packages/voltaire-zig/docs/` (Zig 0.17.1 & `ArrayList.empty`), `.smithers/HOME.ts` -> `.smithers/home.json`, `.smithers/wiki/pages/`, and `.smithers/mythical/epics.json` strictly accurate.
   - Verify `scripts/smthrs ci //.smithers:factory-check //.smithers:home-check //.smithers:wiki-check //.smithers:mythical-check //.smithers:factory-test` and `node scripts/audit-report.mjs --strict` pass with `factory-and-ci=100`.
4. **Add useful tests and cross-language / property verification**
   - Maintain byte-identical Zig <-> TS cross-language vector parity for post-quantum crypto (`ML-DSA`, `ML-KEM`, `LeanSphincs`), `AesGcm` (including PBKDF2-HMAC-SHA256), `FrameTransaction` (EIP-8141/8250/8288), and `Hardfork` (all 21 forks Frontier -> Bogotá).
   - Cross-verify hand-rolled ABI encoders in `packages/voltaire-ts/src/standards/` (ERC-20, ERC-721, ERC-1155, ERC-165) against canonical `Abi.encode` so padding/offset bugs cannot recur.
5. **Repo-specific gardening tasks for `evmts/voltaire`**
   - Audit all 21 hardfork variants (Frontier through Amsterdam & Bogotá/Hegotá) across Zig (`hardfork.zig`, `Eips.zig`), TS (`Hardfork/constants.js`, `GasConstants/types.ts`), `spec-compliance.mdx`, `docs/docs-index.test.ts`, and `llms.txt`.
   - Burn down Uphill TigerStyle `function-length` opportunities (33 TS + 19 Zig remaining) cleanly in small refactors with zero behavior change.
   - Triage the Dependabot devDependency security backlog (`astro`, `mintlify`, `typedoc`, `@playwright/test`) in isolated sandboxes.
6. **Flag major issues and blockers clearly at the end**
   - Surface Dependabot security alerts, scope-decision issues (`#93`, `#106`, `#318`, `#364`, `#365`), subpath export decisions (`MlDsa`/`MlKem`/`LeanSphincs`/`FrameTransaction`), or Uphill baseline refresh recommendations for Will.

## Graduated Deterministic Smithers Cloud Crons

These recurring checks already run automatically via `.smithers/workflows/` and `.smithers/factory.json`:

- **`hardfork-parity`** (`20 5 * * *`, `America/Los_Angeles` + `manual`): Checks Zig/TS hardfork (Frontier -> Bogotá), post-quantum crypto, ERC standards parity, and docs/`llms.txt` freshness.
- **`gardening`** (`10 6 * * *`, `America/Los_Angeles` + `manual`): Verifies this gardening prompt and runs factory/home/wiki/mythical/trust tests plus Uphill `audit-report.mjs --strict` and Zig/TS lint checks.
- **`security-audit`** (`0 2 * * *`) and **`ci-health`** (`0 10 * * 1`): Existing Dispatcher schedules preserved in `.smithers/FACTORY.ts` / `.smithers/factory.json`.
