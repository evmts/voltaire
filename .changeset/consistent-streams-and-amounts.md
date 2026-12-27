---
"@tevm/voltaire": patch
---

Transaction tracking now checks the requested hash against the transaction and receipt. Pending subscriptions honor their retry budget and stop emitting events after cancellation. Handle an error from the subscription when retries run out.

Block backfills reject invalid chunk sizes before contacting the provider. Use positive integers for both chunk options. Block watches report the current chain head even when starting at an older block.

Decimal Gwei amounts now support scientific notation. Pass decimal strings instead of hexadecimal amounts to the decimal Ether and Gwei constructors. Converting negative or oversized amounts to Uint256 now throws.
