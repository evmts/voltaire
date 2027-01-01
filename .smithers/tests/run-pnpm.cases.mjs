import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, it } from "node:test";
import { fileURLToPath } from "node:url";

const runner = fileURLToPath(new URL("../run-pnpm.sh", import.meta.url));
const lock = ".smithers/cache/pnpm-install.lock";
const install = ["install", "--frozen-lockfile", "--prefer-offline", "--reporter=silent"];
const target = ["--filter", "@tevm/voltaire", "run", "test:run"];

function workspace(t) {
  const cwd = mkdtempSync(join(tmpdir(), "voltaire pnpm-"));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  const bin = join(cwd, "bin");
  mkdirSync(bin);
  // Only these tools are on PATH. A real pnpm can never run.
  for (const tool of ["mkdir", "rmdir", "rm"]) symlinkSync(`/bin/${tool}`, join(bin, tool));

  // Record lock state and each argument, including empty strings and newlines.
  writeFileSync(
    join(bin, "pnpm"),
    String.raw`#!/bin/sh
set -eu
state=free
if [ -d "$LOCK" ]; then state=locked; fi
printf '%s\0' "$state" "$#" "$@"
if [ ! -f called ]; then
  : > called
  if [ -f occupy-lock ]; then : > "$LOCK/unfinished"; fi
  exit "$INSTALL_STATUS"
fi
if [ "$TARGET_STATUS" = SIGTERM ]; then kill -TERM "$$"; fi
exit "$TARGET_STATUS"
`,
    { mode: 0o700 },
  );

  // Advance a competing owner by one poll without scheduling races or wall-clock sleeps.
  writeFileSync(
    join(bin, "sleep"),
    String.raw`#!/bin/sh
set -eu
read -r remaining < "$LOCK/remaining"
printf 'wait\0'
if [ "$remaining" -eq 1 ]; then
  rm "$LOCK/remaining"
  rmdir "$LOCK"
else
  echo "$((remaining - 1))" > "$LOCK/remaining"
fi
`,
    { mode: 0o700 },
  );
  return cwd;
}

function invoke(cwd, args, installStatus, targetStatus) {
  rmSync(join(cwd, "called"), { force: true });
  const result = spawnSync("/bin/sh", [runner, ...args], {
    cwd,
    env: {
      PATH: join(cwd, "bin"),
      LOCK: lock,
      INSTALL_STATUS: String(installStatus),
      TARGET_STATUS: String(targetStatus),
    },
    encoding: "utf8",
    timeout: 5000,
    killSignal: "SIGKILL",
  });
  assert.ifError(result.error);
  return result;
}

function checkRun(cwd, { waits = 0, installStatus = 0, targetStatus = 0, args = target }) {
  if (waits > 0) {
    mkdirSync(join(cwd, lock), { recursive: true });
    writeFileSync(join(cwd, lock, "remaining"), `${waits}\n`);
  }
  const result = invoke(cwd, args, installStatus, targetStatus);

  // The protocol is a locked install followed, only on success, by an unlocked command.
  const trace = [...Array(waits).fill("wait"), "locked", String(install.length), ...install];
  if (installStatus === 0) trace.push("free", String(args.length), ...args);
  const outcome = installStatus || targetStatus;
  const context = `waits=${waits}, install=${installStatus}, target=${targetStatus}: ${result.stderr}`;
  assert.deepEqual(result.stdout.split("\0"), [...trace, ""], context);
  assert.equal(existsSync(join(cwd, lock)), false, `left an install lock behind: ${context}`);
  assert.equal(result.signal, outcome === "SIGTERM" ? "SIGTERM" : null, context);
  assert.equal(result.status, outcome === "SIGTERM" ? null : outcome, context);
}

describe("run-pnpm.sh install serialization", () => {
  const statuses = [0, 1, 126, 127, 255];
  for (const waits of [0, 1, 2]) {
    it(`matches every reachable exit trace after ${waits} busy polls`, (t) => {
      const cwd = workspace(t);
      for (const installStatus of statuses) {
        // A failed install has no command outcome.
        for (const targetStatus of installStatus === 0 ? statuses : [0]) {
          checkRun(cwd, { waits, installStatus, targetStatus });
        }
      }
    });
  }

  it("reuses the cache after failure and preserves argument boundaries", (t) => {
    const cwd = workspace(t);
    checkRun(cwd, { waits: 1, installStatus: 42 });
    checkRun(cwd, { targetStatus: 23, args: [...target, "--", "", "two words", "*", "line\nbreak", "$HOME"] });
    checkRun(cwd, { args: [] });
  });

  it("exposes command termination by signal to the caller", (t) => {
    checkRun(workspace(t), { targetStatus: "SIGTERM" });
  });

  it("stops before dispatch when a successful install leaves a nonempty lock", (t) => {
    const cwd = workspace(t);
    writeFileSync(join(cwd, "occupy-lock"), "");
    const result = invoke(cwd, target, 0, 0);
    assert.equal(result.signal, null);
    assert.notEqual(result.status, 0);
    assert.deepEqual(result.stdout.split("\0"), ["locked", String(install.length), ...install, ""]);
    assert.equal(existsSync(join(cwd, lock, "unfinished")), true);
  });
});
