#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import { spawnSync } from "node:child_process";

const dir = path.dirname(new URL(import.meta.url).pathname);
const repoRoot = path.resolve(dir, "..");
const selfCheck = process.argv.includes("--self-check");
const lines = fs.readFileSync(path.join(dir, "suite.jsonl"), "utf8").trim().split("\n").filter(Boolean);

let passed = 0;
for (const ln of lines) {
  const rec = JSON.parse(ln);
  const t0 = Date.now();
  const res = spawnSync(process.execPath, [path.join(dir, rec.checker), ...(selfCheck ? ["--self-check"] : [])], {
    cwd: repoRoot,
    encoding: "utf8",
    timeout: 30_000,
  });
  const dt = Date.now() - t0;
  if (res.status === 0) {
    passed += 1;
    console.log(`PASS ${rec.id} (${dt}ms)`);
  } else {
    console.error(`FAIL ${rec.id} (${dt}ms): ${(res.stderr || res.stdout).trim()}`);
  }
}
console.log(`\nvoltaire agent evals: ${passed}/${lines.length} passed (${((passed / lines.length) * 100).toFixed(1)}%)`);
if (passed !== lines.length) process.exit(1);
