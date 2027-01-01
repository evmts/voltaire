---
"@tevm/voltaire": patch
---

Fix provider, stream and interoperability defects:

- `BlockStream` retries missing receipts instead of dropping them, and rejects a receipt that a reorg moved to another block.
- `EventStream` applies its retry options to rate limits at the minimum range.
- `HttpProvider` retries HTTP 408, 429, 502, 503 and 504 responses that carry a JSON-RPC error body. It no longer resends a transaction (any `*_send*` method, such as `eth_sendTransaction`, `eth_sendRawTransaction` or `wallet_sendCalls`) after a timeout, network failure or gateway error, because the first copy may have been accepted.
- `WebSocketProvider` keeps reconnecting after `disconnect()` and `connect()`, and no longer loses the first subscription notification.
- `InMemoryProvider` yields every new head and returns a specification-shaped `eth_feeHistory`.
- `ForkProvider` answers head-relative reads at the fork block and returns blocks with their transactions.
- `ForkProvider` no longer answers block, log, filter, call and transaction lookups from after the fork point. It used to forward every method it did not know. It now rejects with code 4200 the ones it cannot limit to the fork, such as `eth_subscribe`, `eth_newBlockFilter`, `eth_sendRawTransactionSync`, `txpool_*`, `trace_*` and vendor methods. It also rejects `eth_newFilter` with a `blockHash` or a start after the fork, and block numbers that are not hex quantities.
- `ForkProvider` sends local state changes as overrides with `eth_call`, `eth_estimateGas` and `eth_createAccessList`.
- `Siwe.format` follows EIP-4361 when the statement is absent, and keeps the URI scheme. A message without a statement gains an empty line, so a signature over the old layout no longer verifies if you reformat the message.
- `LT`, `GT`, `SLT` and `SGT` use the top of the stack as the left operand.
- `Siwe.parse` rejects empty `Expiration Time` and `Not Before` fields instead of ignoring the limit.
- `TransactionUrl.parse` accepts ERC-681 scientific notation, `pay-` and `gasLimit`.
- `TransactionUrl.parse` rejects repeated keys instead of dropping all but the last value.
- `LogFilter` accepts the `safe` and `finalized` tags.
- `CompilerVersion.isCompatible` evaluates compound ranges such as `>=0.8.0 <0.9.0`.
