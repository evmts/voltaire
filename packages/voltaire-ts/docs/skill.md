---
name: voltaire
description: Ethereum primitives and cryptography for TypeScript with @tevm/voltaire. Use for validated addresses, hex and bytes, Keccak-256 hashes and function selectors, ABI and RLP encoding, denominations and transactions. Short entry skill from the docs site. The full skills are in evmts/skills.
license: MIT
compatibility: Node 18 or later, Bun or a browser bundler. Examples run on @tevm/voltaire 0.6.1.
metadata:
  author: TEVM
  docs: https://voltaire.tevm.sh
  github: https://github.com/evmts/voltaire
---

# Voltaire

`@tevm/voltaire` gives TypeScript validated Ethereum values (`Address`, `Hex`, `Hash`, `Wei`), encoders (`Abi`, `Rlp`, `Transaction`) and cryptography (`Keccak256`, `Secp256k1`, `EIP712`). Values are plain `Uint8Array` and `bigint` with a compile-time brand, checked once when you construct them.

This file is the short skill the docs site serves. Install the full skills for real work:

```sh
npx skills add evmts/skills --skill voltaire          # @tevm/voltaire: every primitive, patterns, references
npx skills add evmts/skills --skill voltaire-effect   # voltaire-effect: Effect services, providers, contracts
```

## Install

```sh
npm install @tevm/voltaire
```

## Hash, checksum and encode

No key and no network. The comments show what each line prints.

```ts
import { Abi } from "@tevm/voltaire/Abi";
import { Address } from "@tevm/voltaire/Address";
import { Hex } from "@tevm/voltaire/Hex";
import { Keccak256 } from "@tevm/voltaire/Keccak256";

// Keccak-256 of a UTF-8 string, as 32 bytes.
const digest = Keccak256.hashString("hello");
console.log(Hex.fromBytes(digest)); // => 0x1c8aff950685c2ed4bc3174f3472287b56d9517b9c948127319a09a7a36deac8

// The 4-byte selector of a function signature.
console.log(Hex.fromBytes(Keccak256.selector("transfer(address,uint256)"))); // => 0xa9059cbb

// An address is validated when constructed. isValid never throws.
const recipient = Address("0xd8da6bf26964af9d7eed9e03e53415d37aa96045");
console.log(Address.toChecksummed(recipient)); // => 0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045
console.log(Address.isValid("0x1234")); // => false

// ABI-encode an ERC-20 transfer of 1 unit. Keep `as const` so the names and types are checked.
const erc20 = Abi([
  {
    type: "function",
    name: "transfer",
    stateMutability: "nonpayable",
    inputs: [
      { name: "to", type: "address" },
      { name: "amount", type: "uint256" },
    ],
    outputs: [{ type: "bool" }],
  },
] as const);
const calldata = erc20.encode("transfer", [Address.toHex(recipient), 1n]);
console.log(Hex.fromBytes(calldata).slice(0, 10), calldata.length); // => 0xa9059cbb 68
```

## Imports that differ from the rest

Most modules export one value named after the module: `import { Address } from "@tevm/voltaire/Address"`. The same names come from the root, `import { Address, Hex, Keccak256 } from "@tevm/voltaire"`. Three modules differ:

```ts
import { Ether, Gwei, Wei } from "@tevm/voltaire/Denomination";
import * as Transaction from "@tevm/voltaire/Transaction";
import * as Uint from "@tevm/voltaire/Uint";
import { RateLimiter, retryWithBackoff, withRetry } from "@tevm/voltaire/utils";

// Transaction and Uint are namespaces. `import { Transaction }` from the subpath fails.
console.log(typeof Transaction.serialize, typeof Transaction.getSigningHash); // => function function
console.log(Uint.toBigInt(Uint.plus(Uint.from(1n), Uint.from(2n)))); // => 3n

// Denominations are distinct types, so wei and ether cannot be mixed by accident.
console.log(Ether.toWei(Ether("1.5"))); // => 1500000000000000000n
console.log(Gwei.toWei(Gwei("30")), Wei(1n)); // => 30000000000n 1n

// utils has no `retry`, `rateLimit` or `batch`. These are the names.
console.log(typeof retryWithBackoff, typeof withRetry, typeof RateLimiter); // => function function function
```

## Rules

- Construct values with `Address(...)`, `Hex.from(...)`, `Wei(...)`. Do not cast with `as AddressType`: the cast skips validation.
- Constructors throw on bad input. For user input call `Address.isValid(input)` first.
- `Secp256k1.sign` and `EIP712.signTypedData` take a private key. Never put a real key in source, a prompt or a log.
- `HttpProvider` and `WebSocketProvider` in `@tevm/voltaire/provider` send requests to the URL you pass. Nothing else in this file touches the network.

## Find the rest

- Docs for agents: [llms.txt](https://voltaire.tevm.sh/llms.txt) and [llms-full.txt](https://voltaire.tevm.sh/llms-full.txt).
- Docs search over MCP, read-only: `claude mcp add --transport http voltaire https://voltaire.tevm.sh/mcp`.
- [Primitives](https://voltaire.tevm.sh/primitives) and [cryptography](https://voltaire.tevm.sh/crypto) references.
- Voltaire also uses the word "Skills" for copyable TypeScript modules (providers, contract wrappers, hooks). Those are source files you copy from the [Skills catalog](https://voltaire.tevm.sh/skills), not agent skills.
