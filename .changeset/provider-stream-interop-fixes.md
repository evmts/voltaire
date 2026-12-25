---
"@tevm/voltaire": patch
---

Fix provider, stream and interoperability defects:

- `BlockStream` retries missing receipts instead of dropping them, and rejects non-positive chunk sizes.
- `EventStream` applies its retry options to rate limits at the minimum range.
- `HttpProvider` retries HTTP 408, 429, 502, 503 and 504 responses that carry a JSON-RPC error body.
- `WebSocketProvider` keeps reconnecting after `disconnect()` and `connect()`, and no longer loses the first subscription notification.
- `InMemoryProvider` yields every new head and returns a specification-shaped `eth_feeHistory`.
- `ForkProvider` answers head-relative reads at the fork block and returns blocks with their transactions.
- `ForkProvider` no longer answers from blocks after the fork point, and sends local state changes as overrides with `eth_call`, `eth_estimateGas` and `eth_createAccessList`.
- `Siwe.format` follows EIP-4361 when the statement is absent, and keeps the URI scheme.
- `LT`, `GT`, `SLT` and `SGT` use the top of the stack as the left operand.
- `Siwe.parse` rejects empty `Expiration Time` and `Not Before` fields instead of ignoring the limit.
- `TransactionUrl.parse` accepts ERC-681 scientific notation, `pay-` and `gasLimit`.
- `TransactionUrl.parse` rejects repeated keys instead of dropping all but the last value.
- `LogFilter` accepts the `safe` and `finalized` tags.
- `CompilerVersion.isCompatible` evaluates compound ranges such as `>=0.8.0 <0.9.0`.
