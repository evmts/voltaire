#!/usr/bin/env bash
# Run the same generator against both pinned execution-apis gitlinks.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fetch_archive() {
    mkdir -p "$3"
    curl --retry 3 -fsSL "https://codeload.github.com/$1/tar.gz/$2" |
        tar xz --strip-components=1 -C "$3"
}
fetch_archive evmts/json-rpc dcf49eca84e755b7d612ad0ec9df96a26e9bf543 "$work/reference"
zig build-exe "$work/reference/tools/generate.zig" -femit-bin="$work/generate"

generate() {
    local folder="$work/$1"
    mkdir -p "$folder/src"
    # Start with hand-written wire types only. No checked-in method can mask a missing output.
    cp -R "$work/reference/src/types" "$work/reference/src/types.zig" "$folder/src/"
    fetch_archive ethereum/execution-apis "$2" "$folder/execution-apis"
    (
        cd "$folder/execution-apis"
        bun install --frozen-lockfile --ignore-scripts >"$folder/install.log" 2>&1 || { tail -12 "$folder/install.log"; exit 1; }
        bun run build:spec >"$folder/build.log" 2>&1 || { tail -12 "$folder/build.log"; exit 1; }
    )
    (
        cd "$folder"
        "$work/generate" >generate.log 2>&1 || { tail -20 generate.log; exit 1; }
        tail -1 generate.log
    )
}
generate voltaire f910189261255eb0ebc49ee0e6f10f48562a41c3
generate json-rpc c138ce09bc9d52cf5c4e77d077a23cb2bef96790
node scripts/jsonrpc/compare.mjs "$work"
cp -R packages/voltaire-zig/src/jsonrpc "$work/local"
cp scripts/jsonrpc/wire.zig "$work/"
zig test "$work/wire.zig"
