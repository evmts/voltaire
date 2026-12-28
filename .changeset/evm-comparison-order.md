---
"@tevm/voltaire": patch
---

Compare the top stack item with the second in the TypeScript `LT`, `GT`, `SLT` and `SGT` handlers, as the EVM and the Zig handlers do. They compared the second with the top, so `PUSH1 1 PUSH1 2 LT` returned 1. `POP` now costs 2 gas instead of 3.
