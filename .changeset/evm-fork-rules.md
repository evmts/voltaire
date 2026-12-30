---
"@tevm/voltaire": patch
---

Correct gas and opcode rules in `@tevm/voltaire/evm`:

- `POP` costs 2 gas, not 3, on every fork.
- `SLOAD` costs 50, 200 or 800 gas before Berlin, instead of the Berlin prices.
- `SSTORE` follows the original rules before Istanbul, and EIP-1283 in Constantinople.
- `EXP` costs 10 gas per exponent byte before Spurious Dragon.
- `SELFBALANCE` before Istanbul and `BASEFEE` before London return `InvalidOpcode`.
- `DIFFICULTY` returns the difficulty before the Merge even when the frame also has a `prevrandao` value.
