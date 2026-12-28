# AGENTS.md — Voltaire (`evmts/voltaire`)

Follow the [Uphill rules](.agents/uphill/rules.md), which `uphill rules --write` rewrites from each metric's description: @.agents/uphill/rules.md

All engineering standards in [`CLAUDE.md`](CLAUDE.md) and Uphill rules in [`.agents/uphill/rules.md`](.agents/uphill/rules.md) apply to every agent working on Voltaire.

Voltaire (`evmts/voltaire`) is the Ethereum primitives and cryptography foundation of the [Tevm](https://tevm.sh) stack (consumed by Guillotine, guillotine-mini, ZEVM, Tevm, tevm-effect, Stax, and Tevm Games). Maintainers use [Smithers](https://smithers.sh) strictly as engineering/CI factory tooling for caching, audits, and agent workflows—never as a runtime dependency for Voltaire users.

## Version Control

Use Jujutsu (`jj --no-pager`) for all repository version-control operations (status, diff, log, workspaces, bookmarks, fetch, push). Never invoke raw `git` CLI directly.

## Interact Through Smithers Cloud MCP

Every agent (Claude Code, Codex, Antigravity, Cursor) should connect to Voltaire's live Smithers Cloud MCP server declared in [`.mcp.json`](.mcp.json):

- **Endpoint:** `https://smithers.sh/evmts/voltaire/mcp`
- **Web Factory UI:** `https://smithers.sh/evmts/voltaire`
- **Engineering Wiki:** `https://smithers.sh/evmts/voltaire/-/wiki` (`.smithers/wiki/pages/`)
- **Mythical History:** `.smithers/mythical/epics.json` and `.smithers/wiki/pages/mythical-history.md`

Use the Smithers MCP server to inspect files/refs/docs, read and file issues, draft TODOs, inspect pull requests and stacked changesets, discover and run flows, and inspect artifacts. Every write is attributed as `<login> (agent)`. Person-only operations (merging, final triage, committing TODOs, writing secrets) remain human maintainer actions.

For repository changes, an independent AI reviewer such as Fable can complete the review. Authorized agents may land changes after addressing findings and passing required checks. Use GitHub pull requests for landing. No additional human approval is required. Smithers-native permissions and release requirements remain separate.

## One-Time Sandbox & Agent Authentication

```sh
# Check live MCP reachability and trusted vs untrusted execution posture
node scripts/smthrs-auth.mjs status

# Print one-time BYOA pairing / OAuth 2.1 PKCE attach commands
node scripts/smthrs-auth.mjs attach-instructions

# Mint a short-lived scoped sandbox token into a mode-0600 file (requires SMITHERS_TOKEN)
node scripts/smthrs-auth.mjs mint --scope read:runs --ttl 15m --out /tmp/voltaire-sandbox.token
```

## Shared Object Store & Execution Trust

- Shared build cache: `https://build.smithers.sh` (configured in `.smithers/WORKSPACE.ts`).
- Shared run artifact store: `http://artifacts.smithers.internal/<name>` inside Smithers Cloud sandboxes (Cloudflare R2).
- **Trusted runs** (controlled Smithers Cloud sandboxes on `main` and maintainer sessions) may populate the shared cache via `SMITHERS_CACHE_WRITE_TOKEN`.
- **Untrusted / external contributor runs** are welcomed and encouraged, execute with read-only cache access (`SMITHERS_CACHE_READ_TOKEN`), and can never write to the shared cache, skip gates, or modify `protectedPaths` without maintainer approval.

## Agent DevX, Microarchitecture & Constant-Time Observability

```sh
bash scripts/agent-env.sh --doctor                               # Verify Zig 0.17.1, smthrs, llvm-mca, xctrace/perf
node scripts/observability-lint.mjs --stats                      # Workflow concurrency, cache hygiene, microarch & docs drift
bash scripts/agent-env.sh -- zig build test-microarch            # Hot-struct cache-line gates, PMU & constant-time unit tests
bash scripts/agent-env.sh -- zig build bench-microarch-build -Doptimize=ReleaseFast
./zig-out/bin/voltaire-microarch-bench --iterations=15 --warmup=3 --check-invariants --json benchmark/microarch-baselines/latest.json
node scripts/arch-profile.mjs static --binary ./zig-out/bin/voltaire-microarch-bench --cpu apple-m3
node scripts/arch-profile.mjs compare <base.json> <cand.json>    # Mann-Whitney U + 95% bootstrap CI
node evals/validate-suite.mjs && node evals/runner.mjs --self-check
```

Smithers Coding Factory flows `microarch-audit` and `opt-loop` encode the repeatable profiling and optimization loop (`.smithers/prompts/opt-loop.md`).

## Required Verification Before Landing

```sh
scripts/smthrs ci //.smithers:factory-check //.smithers:home-check //.smithers:wiki-check //.smithers:mythical-check //.smithers:factory-test
node scripts/audit-report.mjs --strict
zig build && zig build test && zig build fuzz
pnpm --filter @tevm/voltaire run typecheck
pnpm --filter @tevm/voltaire run test:run
pnpm run formal:verify
```
