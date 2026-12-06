#!/usr/bin/env node
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";

const lint = spawnSync(process.execPath, ["scripts/observability-lint.mjs", "--stats"], { encoding: "utf8" });
assert.equal(lint.status, 0, `observability-lint failed: ${lint.stdout}\n${lint.stderr}`);
const doc = spawnSync("bash", ["scripts/agent-env.sh", "--doctor"], { encoding: "utf8" });
assert.equal(doc.status, 0, `agent-env failed: ${doc.stderr}`);
assert.equal(doc.stdout.includes("0.17.1"), true, "agent-env must resolve Zig 0.17.1");
