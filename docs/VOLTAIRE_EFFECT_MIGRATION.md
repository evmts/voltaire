# voltaire-effect: supported versions and migration

Checked 2026-12-25 against npm and `main` at `2337cfad`.

## Status

- `voltaire-effect@1.0.1` is the newest version on npm. It targets Effect 3.
- `2.0.0`, the Effect 4 rewrite, was versioned in this repository but never published. `npm install voltaire-effect@2` fails with `ETARGET`.
- `packages/voltaire-effect` is no longer on `main`, so the release workflow cannot publish it. The 2.0.0 source is at [`a7a7d949`](https://github.com/evmts/voltaire/tree/a7a7d949885a207fdcd1ac1662a352d402211080/packages/voltaire-effect).
- Whether to publish 2.x or retire the package is an open maintainer decision. See [Release decision](#release-decision).

## What to install today

### Effect 3: stay on 1.0.1

Pin all four packages and commit the lockfile:

```bash
npm install --save-exact voltaire-effect@1.0.1 @tevm/voltaire@0.4.0 effect@3.22.6 @effect/platform@0.94.5
```

`voltaire-effect@1.0.1` has an exact peer dependency on `@tevm/voltaire@0.4.0`:

| Command | Result with npm 10 |
| --- | --- |
| `npm install voltaire-effect @tevm/voltaire effect` | Succeeds, but installs `@tevm/voltaire@0.4.0`, not the latest |
| `npm install voltaire-effect@1.0.1 @tevm/voltaire@0.7.0` | `ERESOLVE` |
| `npm install voltaire-effect@1.0.1 @tevm/voltaire@0.4.0 effect@4.1.1` | `ERESOLVE` |

Do not use `--legacy-peer-deps` or an override to pair 1.0.1 with a newer `@tevm/voltaire`. That pair is untested.

Entry points in 1.0.1:

| Import | Works |
| --- | --- |
| `voltaire-effect`, `/primitives`, `/crypto`, `/services` | Yes |
| `voltaire-effect/native` | Bun only. It imports `bun:ffi` |
| `voltaire-effect/jsonrpc` | No. The files were not packed |
| `voltaire-effect/primitives/Abi` and other deep paths | No. Use `import { Abi } from 'voltaire-effect/primitives'` |
| `voltaire-effect/transport` | No. 2.x only |

### Effect 4: no published voltaire-effect

- Call `@tevm/voltaire` directly and wrap calls in `Effect.try` or `Effect.tryPromise`.
- Or evaluate [`@tevm/effect`](https://github.com/evmts/tevm-effect). Version 2.0.1 is on npm, uses Effect 4, and installs beside `@tevm/voltaire@0.7.0`. It has transports, JSON-RPC actions, contracts and signers, but a different API. It is not a drop-in replacement and does not provide Effect wrappers for every Voltaire primitive.

Do not depend on the 2.0.0 source through a git URL. The package needs a build step, and its manifest contains `workspace:` ranges that only resolve inside this repository.

## Moving from 1.x to 2.x

Only relevant if 2.x is published. This is a rewrite, not an upgrade in place:

| Area | 1.0.1 | 2.0.0 source |
| --- | --- | --- |
| Effect | `^3.19.0` plus `@effect/platform` | 4.x, no `@effect/platform` |
| Root exports | 445 | 145, of which 75 names also exist in 1.0.1 |
| `/primitives` namespaces | 142 | 9: `Abi`, `Address`, `Hash`, `Hex`, `Signature`, `Siwe`, `Transaction`, `Uint`, `Unit` |
| New subpaths | | `/errors`, `/transport`, `/provider`, `/contract`, `/signer`, `/streams`, `/standards` |
| Removed subpaths | `/native`, `/jsonrpc` | |
| Transport settings | `FiberRef` | `Context.Reference`: `RpcTimeout`, `RpcRetry`, `RpcTracing`, `RpcHooks` |
| Provider setup | `HttpProvider(url)` requires an `HttpClient` layer. `HttpProviderFetch(url)` supplies its own. | One layer, such as `HttpProvider(url)` |
| `makeContractRegistry` | Returns a `Layer` | Returns `{ Service, layer }` |

A shared name does not mean a shared signature. To migrate:

1. Move the application to Effect 4 first.
2. Replace imports of primitives that 2.x dropped with `@tevm/voltaire`.
3. Replace `FiberRef` overrides and layered provider setup as shown above.
4. Run the type checker. Removed names and changed signatures surface there.

## Release decision

Publishing, deprecating and removing are separate maintainer actions. Nothing here performs them.

| Option | Effect on dependents | Work left |
| --- | --- | --- |
| **A. Publish 2.x** (recommended) | Effect 4 users get an install that works with current `@tevm/voltaire` | Restore the package from `a7a7d949`, apply the manifest changes below, restore its CI, publish |
| **B. Retire** | 1.0.1 stays installable but frozen | `npm deprecate` pointing here, and remove the 2.x examples from the docs |

A is recommended because the source still passes its own checks. B is the better choice if nobody will maintain the package.

### Manifest changes for option A

`workspace:^` would publish as `^0.7.0`, and `effect` is pinned to exactly `4.1.1`, which excludes current Effect. Tested values:

```json
{
  "dependencies": { "vibelang-runtime": "0.0.16" },
  "peerDependencies": {
    "@tevm/voltaire": ">=0.4.0 <0.8.0",
    "effect": "^4.1.1"
  }
}
```

Build with `vibelang@0.0.16` to match the runtime.

### Evidence

The 2.0.0 source at `a7a7d949` passed typecheck, build and its 35 tests in each of these setups:

| `@tevm/voltaire` | `effect` | VibeLang |
| --- | --- | --- |
| 0.4.0, 0.6.1, 0.7.0 | 4.1.1 | 0.0.13 |
| 0.7.0 | 4.2.1 | 0.0.16 |

A tarball packed with the manifest above then installed with npm next to each pairing of `@tevm/voltaire` 0.4.0, 0.6.1, 0.7.0 and `effect` 4.1.1, 4.2.2. All 11 subpaths loaded in Node 22, and a TypeScript consumer with `strict` and `skipLibCheck` enabled compiled and ran against `TestTransport`. With `skipLibCheck` disabled, the published `@tevm/voltaire@0.7.0` declarations reported four errors. No live RPC endpoint was used.

### Check a candidate before publishing

```bash
node scripts/voltaire-effect-compat.mjs --tarball voltaire-effect-2.0.0.tgz \
  --voltaire 0.4.0,0.6.1,0.7.0 --effect 4.1.1,4.2.2
```

Use a trusted build with explicit export subpaths. The checker imports the installed code. It does not support wildcard or string-only export maps.

The script fails on `workspace:` ranges, exact peer pins, exports whose files were not packed, installs that do not resolve, and subpaths that do not load. Extend `--voltaire` and the peer range when a new `@tevm/voltaire` minor ships.

After publishing 2.x, update the entry point list in `packages/voltaire-ts/docs/voltaire-effect.test.ts` and remove the notices from the pages that use `voltaire-effect/transport`.
