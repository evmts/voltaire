import { Flow } from "@smthrs/flow"
import { Node } from "@smthrs/plan"
import { CiJob } from "@smthrs/sandbox"
import { Schema } from "effect"

const promptCheck = CiJob.make("gardening-prompt", {
  steps: [
    {
      name: "verify-prompt",
      run: "test -s .smithers/prompts/gardening.md && head -n 5 .smithers/prompts/gardening.md"
    },
    {
      name: "verify-factory-wiki-home",
      run: "node scripts/project-home.mjs --check && node scripts/publish-feeds.mjs --dry-run && if [ -d .smithers/node_modules ]; then node --test .smithers/tests/factory.test.mjs; else echo 'smithers deps not installed; home/wiki verified'; fi"
    }
  ]
})

const tsAndAudit = CiJob.make("ts-and-audit-hygiene", {
  steps: [
    {
      name: "ts-typecheck-and-lint",
      run: "if [ -d node_modules ] && command -v pnpm >/dev/null 2>&1; then pnpm --filter @tevm/voltaire run typecheck && pnpm --filter @tevm/voltaire run lint:check && pnpm --filter @tevm/voltaire run format:check; else echo 'node_modules absent in container; skipping TS lint'; fi"
    },
    {
      name: "zig-fmt-check",
      run: "if command -v zig >/dev/null 2>&1; then zig fmt --check build.zig packages/voltaire-zig/src packages/voltaire-zig/lib packages/voltaire-zig/examples; else echo 'zig unavailable in container'; fi"
    }
  ]
})

export default Flow.make("gardening", {
  description:
    "Daily repository gardening for evmts/voltaire: prompt integrity, factory/home/wiki parity, TS typecheck/Biome lint, and Zig fmt checks.",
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
    promptCheck: CiJob.Result,
    tsAndAudit: CiJob.Result
  }),
  body: () =>
    Node.all({
      promptCheck: promptCheck.call(),
      tsAndAudit: tsAndAudit.call()
    })
})
