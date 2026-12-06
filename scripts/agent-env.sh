#!/usr/bin/env bash
# Deterministic Agent DevX Environment Bootstrap for evmts/voltaire
# Usage:
#   source scripts/agent-env.sh
#   bash scripts/agent-env.sh --doctor
#   bash scripts/agent-env.sh -- zig build test-microarch
set -euo pipefail

ZIG_VERSION="0.17.1"
for cand in \
  "${ZIG_BIN:-}" \
  "$HOME/.zvm/${ZIG_VERSION}/zig" \
  "$HOME/zig-${ZIG_VERSION}/zig" \
  "$HOME/.local/share/mise/installs/zig/${ZIG_VERSION}/bin/zig" \
  "$(command -v zig 2>/dev/null || true)"; do
  if [ -n "$cand" ] && [ -x "$cand" ]; then
    ZIG_BIN="$cand"
    export PATH="$(dirname "$cand"):$PATH"
    break
  fi
done
export ZIG_BIN="${ZIG_BIN:-zig}"

for dir in \
  "$HOME/.local/bin" \
  "$HOME/.bun/bin" \
  "$HOME/.cargo/bin" \
  "/opt/homebrew/opt/llvm/bin" \
  "/opt/homebrew/opt/llvm@20/bin" \
  "/opt/homebrew/Cellar/llvm/23.1.6/bin" \
  "/opt/homebrew/Cellar/llvm@20/20.1.8/bin" \
  "/usr/lib/llvm-20/bin"; do
  [ -d "$dir" ] && export PATH="$dir:$PATH"
done

if [ "$(uname -s)" = "Darwin" ] && [ -z "${SDKROOT:-}" ] && command -v xcrun >/dev/null 2>&1; then
  SDKROOT="$(xcrun --show-sdk-path 2>/dev/null || true)"
  [ -n "$SDKROOT" ] && export SDKROOT
fi

if [ "${1:-}" = "--doctor" ]; then
  echo "=== Voltaire Agent Environment Doctor ==="
  echo "host:       $(uname -s) $(uname -m)"
  echo "zig:        ${ZIG_BIN} ($("${ZIG_BIN}" version 2>/dev/null || echo missing))"
  echo "node:       $(command -v node 2>/dev/null || echo missing) ($(node -v 2>/dev/null || echo n/a))"
  echo "pnpm:       $(command -v pnpm 2>/dev/null || echo missing) ($(pnpm -v 2>/dev/null || echo n/a))"
  echo "smthrs:     $(command -v smthrs 2>/dev/null || echo missing) ($(smthrs --version 2>/dev/null || echo n/a))"
  echo "llvm-mca:   $(command -v llvm-mca 2>/dev/null || echo missing)"
  echo "objdump:    $(command -v llvm-objdump 2>/dev/null || command -v objdump 2>/dev/null || echo missing)"
  if [ "$(uname -s)" = "Darwin" ]; then
    echo "pmu:        macos-xctrace-cpu-counters ($(command -v xcrun >/dev/null 2>&1 && echo available || echo missing))"
  elif [ -r /proc/sys/kernel/perf_event_paranoid ]; then
    echo "pmu:        linux-perf_event_paranoid=$(cat /proc/sys/kernel/perf_event_paranoid)"
  fi
  exit 0
fi

if [ "${1:-}" = "--" ]; then
  shift
  exec "$@"
fi
