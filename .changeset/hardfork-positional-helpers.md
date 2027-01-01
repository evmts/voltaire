---
"@tevm/voltaire": patch
---

Fix the `Hardfork` comparisons `lt`, `lte`, `gt` and `gte` and the feature checks `supportsEIP1559`, `supportsPUSH0`, `supportsBlobs` and `supportsTransientStorage` to use the first argument as the current fork. For example, `Hardfork.supportsBlobs(Hardfork.CANCUN)` now returns `true`. Existing `.call()` usage continues to work and is now accepted by TypeScript.
