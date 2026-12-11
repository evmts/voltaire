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
        │     └──▶ Release (.github/workflows/release.yml)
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
5. Release review happens on the pull request that adds the changeset and on the Changesets `chore: version packages` pull request, before either merges to `main`. A human maintainer merges both, or explicitly authorizes the merge; the maintainer may delegate the review itself to an independent agent review. Nothing after the merge asks for approval: a successful GitHub Actions `ci.yml` push run on the exact `main` commit is the last gate.
6. Native platform packages publish only when a successful Build Native Bindings run exists for the release commit; otherwise `release.yml` skips them, and `publish-npm.mjs` lists in `optionalDependencies` only native packages confirmed on npm at the release version, so the release ships JS/WASM-only when none are.

## Related Pages

- [[factory-and-mcp]]
- [[wasm-and-ffi]]
- [[backpressure-and-audits]]
- [[mythical-history]]
