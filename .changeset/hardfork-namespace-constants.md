---
"@tevm/voltaire": patch
---

Add the fork constants to the `Hardfork` object exported from `@tevm/voltaire/Hardfork`. `Hardfork.PRAGUE` and the other forks were `undefined` there, so `execute()` from `@tevm/voltaire/precompiles` rejected every call made with them.
