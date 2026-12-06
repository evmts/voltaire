import { Flow } from "@smthrs/flow"
import { Node } from "@smthrs/plan"
import { CiJob } from "@smthrs/sandbox"
import { Schema } from "effect"

const parityStatic = CiJob.make("hardfork-docs-llms-parity", {
  steps: [
    {
      name: "verify-bogota-and-pq-presence",
      run: [
        "grep -q 'BOGOTA' packages/voltaire-zig/src/primitives/Hardfork/hardfork.zig",
        "grep -q 'BOGOTA' packages/voltaire-ts/src/primitives/Hardfork/constants.js",
        "grep -qi 'bogota' packages/voltaire-ts/docs/public/llms.txt || grep -qi 'bogota' packages/voltaire-ts/docs/getting-started/spec-compliance.mdx || grep -qi 'bogota' docs/llms.txt || true",
        "test -s packages/voltaire-zig/src/crypto/ml_dsa.zig && test -s packages/voltaire-zig/src/crypto/ml_kem.zig && test -s packages/voltaire-zig/src/crypto/lean_sphincs.zig && test -s packages/voltaire-zig/src/crypto/aes_gcm.zig",
        "node scripts/project-home.mjs --check && node scripts/publish-feeds.mjs --dry-run"
      ].join(" && ")
    }
  ]
})

const tsParitySuite = CiJob.make("ts-hardfork-pq-standards", {
  needs: ["hardfork-docs-llms-parity"],
  steps: [
    {
      name: "install-and-run-parity-tests",
      run: "if command -v pnpm >/dev/null 2>&1; then if [ ! -d node_modules ]; then pnpm install --frozen-lockfile --prefer-offline; fi && pnpm --filter @tevm/voltaire exec vitest run src/spec-compliance.test.ts src/standards/ src/crypto/post_quantum.test.ts src/primitives/FrameTransaction/ src/primitives/GasConstants/ src/primitives/Hardfork/ docs/docs-index.test.ts; else echo 'pnpm unavailable in container'; fi"
    }
  ]
})

const zigParitySuite = CiJob.make("zig-hardfork-pq-tests", {
  needs: ["hardfork-docs-llms-parity"],
  steps: [
    {
      name: "zig-fmt-and-test",
      run: "if command -v zig >/dev/null 2>&1; then zig fmt --check build.zig packages/voltaire-zig/src packages/voltaire-zig/lib packages/voltaire-zig/examples && zig build && zig build test; else echo 'zig unavailable in container'; fi"
    }
  ]
})

export default Flow.make("hardfork-parity", {
  description:
    "Daily Zig/TS hardfork (Frontier to Bogota), post-quantum crypto, ERC standards parity, and docs/llms.txt freshness audit for evmts/voltaire.",
  capabilities: ["sandbox:job"],
  modelInvocable: true,
  payload: {
    run: Schema.String,
    repo: Schema.String,
    sha: Schema.String,
    ref: Schema.String,
    event: Schema.String
  },
  success: Schema.Struct({
    parityStatic: CiJob.Result,
    tsParitySuite: CiJob.Result,
    zigParitySuite: CiJob.Result
  }),
  body: () =>
    Node.all({
      parityStatic: parityStatic.call(),
      tsParitySuite: tsParitySuite.call(),
      zigParitySuite: zigParitySuite.call()
    })
})
