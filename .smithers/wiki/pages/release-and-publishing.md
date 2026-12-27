---
title: "Release, Docs, and Playground Publishing"
tags: [release, npm, mintlify, playground, changesets, ci]
kind: current
owner: evmts
---

# Release, Docs, and Playground Publishing

Landing a Change on Smithers Cloud pushes `main` to GitHub (`evmts/voltaire`), automatically triggering the complete release and publishing pipeline.

## End-to-End Post-Merge Pipeline

```text
Smithers Cloud Land (person-approved Change, mirror: "push") or merged GitHub pull request
  └──▶ Push to GitHub main
        ├──▶ Smithers Cloud CI (.smithers/flows/ci/flow.ts) + Lighthouse Audit Report
        ├──▶ GitHub Actions CI (.github/workflows/ci.yml) with shared build.smithers.sh cache
        ├──▶ Build Native Bindings (.github/workflows/build-native.yml)
        │     └──▶ Release (.github/workflows/release.yml), after both succeed on the main head
        │           ├──▶ Changesets version PR or `pnpm release` (scripts/publish-npm.mjs)
        │           └──▶ Builds WASM + TS -> verify-packaging --load -> npm publish --provenance
        ├──▶ Docs Publishing (voltaire.tevm.sh via Mintlify + docs-check workflow + docs-publish flow)
        ├──▶ Playground Deploy (playground.tevm.sh via .github/workflows/deploy-playground.yml)
        └──▶ Wiki & Feed Refresh (.smithers/flows/docs-publish/flow.ts -> smithers.sh feeds)
```

## Release Safety Gates

1. `scripts/publish-npm.mjs` refuses to publish unless `CI_VERIFIED_SHA` equals `HEAD` on `refs/heads/main`.
2. `scripts/verify-packaging.mjs --load` imports every exported subpath of `@tevm/voltaire` and `@tevm/zig` before publishing.
3. Publishing uses `--ignore-scripts` and `--provenance` so the exact verified artifacts ship unchanged.
4. `.smithers/flows/release/flow.ts` only rehearses a release (`node scripts/publish-npm.mjs --dry-run` plus the strict Lighthouse audit). It has no approval gate and never publishes; `.github/workflows/release.yml` is the only automated publishing path.
5. Release review happens on the pull request that adds the changeset and on the Changesets `chore: version packages` pull request, before either merges to `main`. Maintainers have assigned the Voltaire npm package family to release agents. An independent Claude Fable session reviews each release change. Once findings are fixed and the repository checks pass, the assigned agent merges the verified pull request through GitHub. Smithers Cloud retains its person-only Land operation. Successful `ci.yml` and `build-native.yml` push runs on the merged `main` commit trigger publication.
6. `release.yml` runs when CI or Build Native Bindings completes and proceeds only when both succeeded on the current `main` head; a superseded commit is skipped. Before publishing a new `@tevm/voltaire`, `scripts/publish-native.mjs` packs all five native platform packages from that Build Native Bindings artifact, submits the missing ones, and waits up to 90 minutes for the public registry to return the verified SHA-512 integrity for every accepted upload. A missing target or mismatched archive stops the parent publish.

## Related Pages

- [[factory-and-mcp]]
- [[wasm-and-ffi]]
- [[backpressure-and-audits]]
- [[mythical-history]]
