import { Flow } from "@smthrs/flow"
import { Node } from "@smthrs/plan"
import { CiJob } from "@smthrs/sandbox"
import { Schema } from "effect"

const profile = CiJob.make("opt-loop-profile", {
  steps: [
    {
      name: "doctor-and-lint",
      run: "bash scripts/agent-env.sh --doctor && node scripts/observability-lint.mjs --stats",
    },
    {
      name: "capture-microarch-and-static-mca",
      run: [
        "bash scripts/agent-env.sh -- zig build bench-microarch-build -Doptimize=ReleaseFast",
        "./zig-out/bin/voltaire-microarch-bench --iterations=15 --warmup=3 --check-invariants --json .smithers/reports/opt-loop-microarch.json",
        "node scripts/arch-profile.mjs static --binary ./zig-out/bin/voltaire-microarch-bench --write-baseline .smithers/reports/opt-loop-static.json || true",
      ].join("\n"),
    },
  ],
})

const gate = CiJob.make("opt-loop-gate", {
  needs: ["opt-loop-profile"],
  steps: [
    {
      name: "verify-microarch-and-evals",
      run: "bash scripts/agent-env.sh -- zig build test-microarch && node evals/runner.mjs --self-check",
    },
  ],
})

export default Flow.make("opt-loop", {
  description:
    "Repeatable hypothesis -> microarch/LLVM-MCA profile -> constant-time & statistical gate optimization loop for evmts/voltaire.",
  capabilities: ["sandbox:job"],
  modelInvocable: true,
  payload: {
    run: Schema.String,
    repo: Schema.String,
    sha: Schema.String,
    ref: Schema.String,
    event: Schema.String,
  },
  success: Schema.Struct({
    profile: CiJob.Result,
    gate: CiJob.Result,
  }),
  body: () =>
    Node.all({
      profile: profile.call(),
      gate: gate.call(),
    }),
})
