---
"@tevm/voltaire": patch
---

Correct the gas of `CALL`, `CALLCODE`, `DELEGATECALL`, `STATICCALL`, `CREATE`, `CREATE2` and `SELFDESTRUCT` in `@tevm/voltaire/evm`:

- Calls and `SELFDESTRUCT` charge 2600 gas for a cold account and 100 for a warm one from Berlin. They charged a flat 700.
- Sending value to an empty account costs 25000 more.
- From Prague, a call to an EIP-7702 account also pays to reach its delegate.
- From Shanghai, init code over 49152 bytes fails. The charge per init code word no longer applies before Shanghai.
- Calls and creations follow the original rules before Tangerine Whistle.

A frame without a `hardfork` now uses the latest rules for these opcodes and for `BALANCE`, `EXTCODESIZE`, `EXTCODECOPY` and `EXTCODEHASH`, as the other opcodes already did. If you start execution yourself, add the sender, the recipient and the precompiles to `frame.accessedAddresses`, or they count as cold.
