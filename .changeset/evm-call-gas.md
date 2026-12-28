---
"@tevm/voltaire": patch
---

Correct the gas of `CALL`, `CALLCODE`, `DELEGATECALL`, `STATICCALL`, `CREATE`, `CREATE2` and `SELFDESTRUCT` in `@tevm/voltaire/evm`:

- From Berlin, calls charge 2600 gas for a cold account and 100 for a warm one. They charged a flat 700. A contract is warm after its creation.
- Sending value to an empty account costs 25000 more.
- From Prague, a call to an EIP-7702 account also pays to reach its delegate.
- From Shanghai, init code over 49152 bytes fails. The charge per init code word no longer applies before Shanghai.
- `SELFDESTRUCT` still costs 5000, plus 2600 for a cold beneficiary from Berlin and 25000 to send a balance to an empty account. It is free before Tangerine Whistle, and records the 24000 refund until London.
- A call stopped by the depth limit returns its 2300 stipend.
- Calls and creations follow the original rules before Tangerine Whistle.

A frame without a `hardfork` now uses the latest rules for these opcodes and for `BALANCE`, `EXTCODESIZE`, `EXTCODECOPY` and `EXTCODEHASH`, as the other opcodes already did.

If you start execution yourself, add the sender, the recipient and the precompiles to `frame.accessedAddresses` as lowercase `0x` strings, or they count as cold. If your host runs child frames, share that set with them and undo their additions when they fail.
