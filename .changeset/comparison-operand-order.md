---
"@tevm/voltaire": patch
---

Fix `LT`, `GT`, `SLT` and `SGT` in `@tevm/voltaire/evm`. They compared their operands in reverse, so `LT` returned the result of `GT` and `SLT` the result of `SGT`. The left operand is now the top of the stack, as the EVM specifies and as `SUB`, `DIV` and the other opcodes already did. If you swapped the operands to work around this, remove the swap.
