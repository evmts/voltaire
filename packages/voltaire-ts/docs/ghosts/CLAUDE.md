# Ghosts Directory

This directory contains additional documentation for LLM context via the MCP server.

## Purpose

The "ghosts" are supplementary how-to guides and examples that:
- Provide extra context to AI assistants using the Voltaire MCP server
- Are NOT included in the main Mintlify navigation (docs.json)
- Cover common tasks and patterns users ask about

## Structure

- `account-abstraction/` - ERC-4337, smart accounts
- `contracts/` - Contract interaction patterns
- `crypto/` - Cryptographic operations
- `defi/` - DeFi protocol interactions
- `encoding/` - ABI, RLP encoding patterns
- `events/` - Event listening and parsing
- `general/` - General Ethereum concepts
- `l2/` - Layer 2 specific guides
- `mcp-evals/` - MCP server evaluation tests
- `network/` - Network and provider patterns
- `nft/` - NFT operations
- `provider/` - Provider configuration
- `security/` - Security best practices
- `signatures/` - Signing and verification
- `testing/` - Testing patterns
- `tests/` - Test fixtures
- `tokens/` - Token operations (ERC-20, etc.)
- `transactions/` - Transaction building and sending
- `wallet/` - Wallet operations

## Usage

These files are indexed by the MCP server's SearchVoltaire tool to provide relevant context when users ask questions. They supplement the main documentation with practical examples.

## Not for Navigation

These pages are intentionally excluded from docs.json navigation. They exist purely as LLM context, not as user-facing documentation pages.

## Test fixture maintenance

Use Node.js 22 or later and a Jujutsu workspace. From the repository root, check
the generator and the two migrated examples offline.

```sh
node --test scripts/generate-ghost-tests.test.mjs
node scripts/generate-ghost-tests.mjs --check \
  packages/voltaire-ts/src/primitives/ChainId/from.test.ts \
  packages/voltaire-zig/examples/typescript/examples.test.ts
```

The scoped check should report zero differences. To refresh a reviewed example,
pass its exact repository-relative source path to `--write`, inspect the result
and repeat the check. A second write should update zero pages.

```sh
node scripts/generate-ghost-tests.mjs --write packages/voltaire-ts/src/primitives/ChainId/from.test.ts
jj --no-pager diff packages/voltaire-ts/docs/ghosts/tests
node scripts/generate-ghost-tests.mjs --check packages/voltaire-ts/src/primitives/ChainId/from.test.ts
```

The script discovers tracked files from its workspace and always writes beneath
`packages/voltaire-ts/docs/ghosts/tests/`. Each new page records the full
repository-relative source path. Package-local URLs stay short. Where both
packages have the same relative file, the Zig package keeps its full path under
the language directory. Other output collisions stop generation.

The generator copies TS/JS test and spec files, Swift files in `swift/Tests/`
and named Zig test blocks from `.zig` and `.zig.md` files. It checks boundaries
and text encoding without executing or compiling the examples. A write requires
explicit sources. It validates the selection, stages changes outside `tests/`,
then replaces each changed page separately. On an interrupted write, inspect
the diff and rerun the scoped check.

Run `node scripts/generate-ghost-tests.mjs --check` for a read-only inventory.
It exits nonzero while any differences or unmatched pages remain. Existing
fixtures are still being migrated.

- `metadata` means the body matches and the legacy header needs updating.
- `changed` means the generated body or delimiters differ. Review the source
  and any historical edits before refreshing.
- `missing` indicates a current source without a generated page.
- `unmatched` indicates a page without a current producing source. Check path
  changes and consumers before moving or consolidating it. For an archive,
  record the original repository, revision and source path once verified.
  The generator never removes unmatched pages.
