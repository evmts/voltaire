# Voltaire Agent Productivity Evals

Deterministic offline evaluation suite complementing `tests/mcp-evals/` to verify agent microarchitecture profiling, constant-time side-channel gating, static I-cache/spill auditing, and observability linting.

```sh
node evals/validate-suite.mjs
node evals/runner.mjs --self-check
scripts/smthrs test //evals:check-suite //evals:self-check
```
