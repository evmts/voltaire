---
"@tevm/zig": patch
---

Split BN254 G1 scalars with precomputed multipliers instead of 512-bit division. Multiplication results are unchanged. `G1.decomposeScalar` now returns smaller halves, and either can be negative. The guillotine-mini ECMUL WebAssembly module shrinks from 33,517 to 26,849 bytes.
