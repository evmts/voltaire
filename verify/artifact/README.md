# RLP artifact check

`check-rlp.mjs` loads the RLP functions from a built or published `@tevm/voltaire`, ESM and CommonJS, and compares them with an independent reference on about 200,000 inputs. The other checks in `verify/` cover source code or models, and `scripts/verify-packaging.mjs --load` only loads the files.

```bash
pnpm --filter @tevm/voltaire build:dist
node verify/artifact/check-rlp.mjs

# A published version
npm pack @tevm/voltaire@0.7.0 && tar -xzf tevm-voltaire-0.7.0.tgz
node verify/artifact/check-rlp.mjs --package package

# Tests: Node 22.13+, no install or build
node --test verify/artifact/check-rlp.test.mjs
```

Exit code: 0 all right, 1 a function is wrong, 2 the check could not run.

- `--entry .` checks the `Rlp` export of another entry point.
- `--large` adds a 2^31-byte string, where signed 32-bit arithmetic first goes wrong. It needs about 10 GB of free memory. `RLP_LARGE=1` turns on its test.
- `--json` prints the results as JSON.

The check tests many inputs and proves nothing about the rest. It has no time limit, so a decoder that never returns hangs it. No workflow runs it; to remove it, delete this directory.
