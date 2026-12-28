# Regenerating the Chain registry

Run from the repository root with Node 24 and the workspace dependencies installed.
The input is the generated JavaScript entry point of `@tevm/chains`. The generator
checks its SHA-256 before importing it. The registry stays outside the runtime bundle.

```sh
registry=$(mktemp -d)
curl -fsSL https://raw.githubusercontent.com/evmts/chains/b2c313852cd4e55ca0b5c3f070cade034f26e615/src/chains.js -o "$registry/chains.mjs"
node scripts/chains/generate.mjs "$registry/chains.mjs"
node scripts/chains/generate.mjs "$registry/chains.mjs" --write
pnpm --filter @tevm/voltaire exec vitest run src/primitives/Chain/
```

Without `--write`, the check compares every public field and tests lookup behavior.
Use `--write` to regenerate after editing the curated choices. To update the
registry, review the upstream revision and digest together, then review the generated
diff. Preserve Voltaire's selected RPC endpoints, explorer names and URLs, Hoodi
alias and public testnet names. Check the upstream
[registry attribution and licenses](https://github.com/evmts/chains/tree/b2c313852cd4e55ca0b5c3f070cade034f26e615)
when adding data sources.
