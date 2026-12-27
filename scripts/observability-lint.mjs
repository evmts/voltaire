#!/usr/bin/env node
/**
 * Voltaire Agent-DevX & Observability Linter.
 *
 * Enforces deterministic CI/observability hygiene:
 *   1. microarch_guards       — pmu.zig and microarch_bench.zig present with comptime cache-line budgets.
 *   2. smithers_cache_hygiene — .smithers/PACKAGE.ts avoids volatile shell commands / unpinned timestamps.
 *   3. workflow_hygiene       — PR GitHub Actions workflows set `concurrency: cancel-in-progress` & timeouts.
 *   4. docs_command_drift     — scripts/* and evals/* referenced in AGENTS.md actually exist.
 */

import fs from "node:fs";
import path from "node:path";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const showStats = process.argv.includes("--stats");
const checks = [];
const stats = { workflowsScanned: 0, prWorkflows: 0, agentsToolRefs: 0 };

function addCheck(name, failures) {
  checks.push({ name, failures });
}

// 1. Microarch guards
{
  const failures = [];
  const pmuPath = path.join(ROOT, "packages/voltaire-zig/src/pmu.zig");
  const maPath = path.join(ROOT, "packages/voltaire-zig/src/microarch_bench.zig");
  if (!fs.existsSync(pmuPath)) failures.push("missing packages/voltaire-zig/src/pmu.zig");
  if (!fs.existsSync(maPath)) failures.push("missing packages/voltaire-zig/src/microarch_bench.zig");
  else {
    const src = fs.readFileSync(maPath, "utf8");
    if (!src.includes("@compileError")) failures.push("microarch_bench.zig missing comptime hot-struct layout budget");
    if (!src.includes("constant_time")) failures.push("microarch_bench.zig missing constant-time side-channel probe");
  }
  addCheck("microarch_guards", failures);
}

// 2. Smithers cache hygiene
{
  const failures = [];
  const pkgPath = path.join(ROOT, ".smithers/PACKAGE.ts");
  if (fs.existsSync(pkgPath)) {
    const src = fs.readFileSync(pkgPath, "utf8");
    if (src.includes("Date.now()") || src.includes("Math.random()")) {
      failures.push(".smithers/PACKAGE.ts contains non-deterministic Date.now()/Math.random() cache buster");
    }
  }
  addCheck("smithers_cache_hygiene", failures);
}

// 3. GitHub Actions workflow hygiene
{
  const failures = [];
  const wfDir = path.join(ROOT, ".github/workflows");
  if (fs.existsSync(wfDir)) {
    for (const f of fs.readdirSync(wfDir).sort()) {
      if (!f.endsWith(".yml") && !f.endsWith(".yaml")) continue;
      stats.workflowsScanned += 1;
      const content = fs.readFileSync(path.join(wfDir, f), "utf8");
      if (/pull_request(?:_target)?:/m.test(content)) {
        stats.prWorkflows += 1;
        if (!/^concurrency:/m.test(content)) {
          failures.push(`.github/workflows/${f}: PR workflow missing concurrency group`);
        } else if (
          !/cancel-in-progress:\s*(?:true|\$\{\{)/m.test(content) ||
          /cancel-in-progress:\s*false\b/m.test(content)
        ) {
          failures.push(`.github/workflows/${f}: PR workflow concurrency must cancel stale PR runs`);
        }
      }
      if (/^\s*jobs:/m.test(content) && !/timeout-minutes:\s*\d+/m.test(content)) {
        failures.push(`.github/workflows/${f}: workflow jobs missing timeout-minutes`);
      }
    }
  }
  addCheck("workflow_hygiene", failures);
}

// 4. AGENTS.md command drift
{
  const failures = [];
  const agentsPath = path.join(ROOT, "AGENTS.md");
  if (fs.existsSync(agentsPath)) {
    const text = fs.readFileSync(agentsPath, "utf8");
    const refs = new Set();
    for (const m of text.matchAll(/\b((?:scripts|evals)\/[A-Za-z0-9_.\-\/]+\.(?:sh|mjs|ts|py|js))\b/g)) {
      refs.add(m[1]);
    }
    stats.agentsToolRefs = refs.size;
    for (const rel of refs) {
      if (!fs.existsSync(path.join(ROOT, rel))) {
        failures.push(`AGENTS.md references missing tool: ${rel}`);
      }
    }
  }
  addCheck("docs_command_drift", failures);
}

let failed = 0;
for (const c of checks) {
  if (c.failures.length === 0) {
    console.log(`  [PASS] ${c.name}`);
  } else {
    failed += 1;
    console.log(`  [FAIL (${c.failures.length})] ${c.name}`);
    for (const f of c.failures) console.log(`      - ${f}`);
  }
}
if (showStats) {
  console.log(
    `  [STATS] checks=${checks.length} workflows=${stats.workflowsScanned} pr_workflows=${stats.prWorkflows} agents_refs=${stats.agentsToolRefs}`,
  );
}
if (failed > 0) process.exit(1);
console.log("observability-lint: all Voltaire observability & DevX gates passed");
