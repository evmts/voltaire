---
"@tevm/voltaire": minor
"@tevm/zig": minor
---

Add ML-DSA (FIPS 204), ML-KEM (FIPS 203), LeanSphincs, EIP-8141 frame transactions, Bogotá hardfork support, and a Zig AES-GCM API.

Behavior changes:

- `Hardfork` gains `BOGOTA`, and the GasConstants `HardforkName` union gains `bogota` and its alias `hegota`. Exhaustive `switch` statements over these types need new cases.
- ERC-165 encoding now right-pads `bytes4`, ERC-1155 encoding pads the `data` offset to 32 bytes, and ERC-20 decoding honors the string offset. Encoded and decoded output differs from 0.6.x for these calls.
