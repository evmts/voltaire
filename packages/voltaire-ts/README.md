# `@tevm/voltaire`

Type-safe Ethereum primitives, cryptography, and EVM execution for TypeScript — backed by Pure TypeScript, WebAssembly, and Bun Native FFI behind one identical API.

**Documentation:** [voltaire.tevm.sh](https://voltaire.tevm.sh) · **Playground:** [playground.tevm.sh](https://playground.tevm.sh)

## Install

```bash
pnpm add @tevm/voltaire
# or: npm install @tevm/voltaire / bun add @tevm/voltaire
```

## Quick Start

```typescript
import { Address, Wei } from "@tevm/voltaire";
import { Abi } from "@tevm/voltaire/Abi";
import { Hex } from "@tevm/voltaire/Hex";
import { Keccak256 } from "@tevm/voltaire/Keccak256";

// Branded 20-byte Uint8Array — validated at construction
const recipient = Address("0xd8da6bf26964af9d7eed9e03e53415d37aa96045");
Address.toChecksummed(recipient); // "0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045"

// Compile-time unit safety (Wei ≠ Gwei ≠ Ether)
const amount = Wei(1_000_000_000_000_000_000n);
Wei.toEther(amount); // "1" (decimal string)

// Selectors and ABI encoding
const selector = Hex.fromBytes(Keccak256.selector("transfer(address,uint256)")); // "0xa9059cbb"
const erc20 = Abi([
	{
		type: "function",
		name: "transfer",
		stateMutability: "nonpayable",
		inputs: [
			{ type: "address", name: "to" },
			{ type: "uint256", name: "amount" },
		],
		outputs: [{ type: "bool" }],
	},
] as const);

const calldata = erc20.encode("transfer", [recipient.toHex(), amount]);
```

## Entrypoints

| Import                      | Backend     | Runtime                  | Use Case                                                              |
| --------------------------- | ----------- | ------------------------ | --------------------------------------------------------------------- |
| `@tevm/voltaire`            | Pure TS     | Browser, Node, Bun, Deno | Default; zero boundary overhead                                       |
| `@tevm/voltaire/<Module>`   | Pure TS     | Browser, Node, Bun, Deno | Subpath tree-shaking (`/Address`, `/Abi`, `/Keccak256`, ...)          |
| `@tevm/voltaire/functional` | Pure TS     | Browser, Node, Bun, Deno | Stateless functions for smallest browser bundles                      |
| `@tevm/voltaire/wasm`       | Zig → WASM  | Browser, Node, Bun, Deno | Faster & smaller crypto (`Keccak256`, `Secp256k1`, `Bls12381`, `KZG`) |
| `@tevm/voltaire/native`     | Zig → C FFI | Bun only                 | Highest server throughput                                             |

## Included Modules

- **Primitives:** `Address`, `Hash`, `Hex`, `Bytes` / `Bytes1`–`Bytes64`, `Uint` / `Uint8`–`Uint256`, `Int8`–`Int256`, `Wei` / `Gwei` / `Ether`, `Abi`, `Rlp`, `Ssz`, `Base64`, `Transaction` (Legacy, EIP-2930, EIP-1559, EIP-4844, EIP-7702), `FrameTransaction` (EIP-8141 Type `0x06`, EIP-8250 keyed nonces), `Eip8288Claim`, `AccessList`, `Authorization`, `Blob`, `Block`, `EventLog`, `Receipt`, `FeeMarket`, `Bytecode`, `Opcode`, `GasConstants`, `Hardfork` (Frontier through Osaka, Amsterdam, and Bogotá/Hegotá), `State`, `Trie`, `Siwe`, `Ens`, `Signature`
- **Cryptography:** `Keccak256`, `SHA256`, `Blake2`, `Ripemd160`, `HMAC`, `Secp256k1`, `P256`, `Ed25519`, `Bls12381`, `BN254`, `X25519`, `MlDsa` (`MlDsa44`/`65`/`87`), `MlKem` (`MlKem512`/`768`/`1024`), `LeanSphincs`, `EIP712`, `KZG`, `Bip39`, `HDWallet`, `Keystore`, `AesGcm`, `ChaCha20Poly1305`
- **EVM & JSON-RPC:** `evm`, `precompiles`, `jsonrpc`, `provider`, `contract`, `stream`, `utils`

## JSON-RPC handler metrics

In Node.js, pass `onRpcComplete` to `createJsonRpcServer` to count calls and measure handler time locally. This example uses an ephemeral loopback port and records one successful call.

```typescript
import { once } from "node:events";
import { createJsonRpcServer } from "@tevm/voltaire/jsonrpc";

const handler = { handle: async () => "ok" };
const totals = { success: 0, error: 0, notifications: 0, durationMs: 0 };
const rpc = createJsonRpcServer(handler, {
	host: "127.0.0.1",
	port: 0,
	onRpcComplete({ notification, outcome, durationMs }) {
		totals[outcome]++;
		if (notification) totals.notifications++;
		totals.durationMs += durationMs;
	},
});
try {
	await once(rpc.server, "listening");
	const response = await fetch(rpc.url, {
		method: "POST",
		body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "ping" }),
	});
	await response.json();
	if (totals.success !== 1) throw new Error("Missing completion event");
} finally {
	await rpc.close();
}
```

The hook receives only the three fields shown, once per dispatched call, including each valid batch member. Requests rejected before dispatch produce no event.

- For calls with an ID (including `null`), `outcome` reflects the encoded reply. A thrown error or an unencodable result counts as `"error"`.
- Notifications have no reply. Their outcome reflects whether the handler succeeded, even when its return value cannot be encoded.
- `durationMs` measures the handler through async settlement. It excludes subsequent batch waiting, encoding, and observer work.

An unreadable request body returns a generic parse error. Plain exceptions from the handler return a generic internal error. To send an intentional client-facing error, throw an object with an integer `code`, a public `message` and optional public `data`. Keep private diagnostics in the handler. The completion hook receives none of these details. The separate `onError` callback handles HTTP server errors such as a port already in use.

The server ignores observer errors and does not wait for returned promises. Keep synchronous work brief and flush any exports at shutdown. Omit the hook to disable measurement.

## Tevm Ecosystem

Voltaire is the primitives and cryptography foundation for the [Tevm](https://tevm.sh) Ethereum stack: [Guillotine](https://guillotine.tevm.sh), [guillotine-mini](https://mini.tevm.sh), [ZEVM](https://zevm.sh), [Tevm](https://tevm.sh), [`tevm-effect`](https://github.com/evmts/tevm-effect), [Stax](https://stack.tevm.sh), and [Tevm Games](https://games.tevm.sh).

## License

MIT
