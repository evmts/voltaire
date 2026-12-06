import { Flow } from "@smthrs/flow"
import { Node } from "@smthrs/plan"
import { CiJob } from "@smthrs/sandbox"
import { Schema } from "effect"

const microarchJob = CiJob.make("voltaire-microarch-audit", {
  steps: [
    {
      name: "observability-lint",
      run: "node scripts/observability-lint.mjs --stats",
    },
    {
      name: "microarch-and-constant-time-tests",
      run: "bash scripts/agent-env.sh -- zig build test-microarch",
    },
    {
      name: "microarch-bench-releasefast",
      run: [
        "bash scripts/agent-env.sh -- zig build bench-microarch-build -Doptimize=ReleaseFast",
        "./zig-out/bin/voltaire-microarch-bench --iterations=15 --warmup=3 --check-invariants --json .smithers/reports/microarch-latest.json",
        "arch=$(uname -m); os=$(uname -s | tr '[:upper:]' '[:lower:]')",
        "base=\"benchmark/microarch-baselines/${arch}-${os}.json\"",
        "if [ -f \"$base\" ]; then node scripts/arch-profile.mjs compare \"$base\" .smithers/reports/microarch-latest.json --max-regression-pct 10; fi",
      ].join("\n"),
    },
    {
      name: "agent-evals-self-check",
      run: "node evals/validate-suite.mjs && node evals/runner.mjs --self-check",
    },
  ],
})

export default Flow.make("microarch-audit", {
  description:
    "Run Voltaire CPU cache-pressure ladders, RLP/Hex branch probes, constant-time side-channel invariant, observability lint, and agent evals.",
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
    audit: CiJob.Result,
  }),
  body: () =>
    Node.all({
      audit: microarchJob.call(),
    }),
})
