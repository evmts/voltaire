---
"@tevm/voltaire": minor
---

Add Osaka (EIP-7594) blob transaction network wrappers to `Transaction.EIP4844`: `CreateBlobSidecar`, `getSidecarVersionedHashes`, `serializeNetworkWrapper`, `deserializeNetworkWrapper`, `assertBlobSidecar`, and `ValidateNetworkWrapper`. Cell proofs need an injected KZG backend such as `c-kzg`.
