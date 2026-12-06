#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";

const dir = path.dirname(new URL(import.meta.url).pathname);
const lines = fs.readFileSync(path.join(dir, "suite.jsonl"), "utf8").trim().split("\n").filter(Boolean);
const ids = new Set();
for (const [idx, ln] of lines.entries()) {
  const rec = JSON.parse(ln);
  for (const k of ["id", "category", "prompt", "checker"]) {
    if (typeof rec[k] !== "string" || !rec[k].trim()) {
      console.error(`line ${idx + 1}: missing ${k}`);
      process.exit(1);
    }
  }
  if (ids.has(rec.id)) process.exit(1);
  ids.add(rec.id);
  if (!fs.existsSync(path.join(dir, rec.checker))) {
    console.error(`missing checker: ${rec.checker}`);
    process.exit(1);
  }
}
console.log(`voltaire evals/validate-suite: ${ids.size} case(s) valid`);
