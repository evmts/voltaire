---
"@tevm/zig": minor
---

Speed up BN254, secp256k1, modular exponentiation, block header encoding, and Merkle Patricia trie roots. The new code allocates less or not at all.

- `BlockHeader.rlpEncodeInto` encodes a header into a caller's buffer. It returns `null` when the buffer is too small.
- `bn254.G1` gains `Affine`, `isOnCurveAffine`, `addAffine`, and `addMixed`. `bn254.FpMont` gains `initUnchecked` and `double`.
- `trie_root` keeps the last value of a repeated key. It previously returned the root of an invalid trie.
