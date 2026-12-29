---
"@tevm/zig": patch
---

Reject new WebSocket requests with error 4900 after a failed frame write, even when the reader has not finished disconnecting. Requests work again on a new connection.
