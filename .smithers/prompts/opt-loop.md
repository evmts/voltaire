# Voltaire Performance, Microarchitecture & Constant-Time Optimization Loop

Run this loop before and after modifying hot Zig/C/WASM primitives (`Hex`, `Rlp`, `Abi`, `Keccak`, `secp256k1`, `constant_time`).

## 1. Baseline
```sh
bash scripts/agent-env.sh --doctor
node scripts/observability-lint.mjs --stats
bash scripts/agent-env.sh -- zig build bench-microarch-build -Doptimize=ReleaseFast
./zig-out/bin/voltaire-microarch-bench --iterations=15 --warmup=3 --check-invariants --json /tmp/voltaire-before.json
node scripts/arch-profile.mjs static --binary ./zig-out/bin/voltaire-microarch-bench --cpu apple-m3 --write-baseline /tmp/voltaire-static-before.json
```

## 2. Diagnose & Verify Constant-Time Invariant
- Check `struct_layouts` (`Address <= 20B`, `Hash <= 32B`, `StorageKey <= 64B`).
- Check `invariant/constant_time_eq` ratio (`<= 1.25x` — any spike indicates a secret-dependent branch leak!).
- Check `static` I-cache bytes, stack spills, and `LLVM-MCA IPC`.

## 3. Gate
```sh
./zig-out/bin/voltaire-microarch-bench --iterations=15 --warmup=3 --check-invariants --json /tmp/voltaire-after.json
node scripts/arch-profile.mjs compare /tmp/voltaire-before.json /tmp/voltaire-after.json --max-regression-pct 5
bash scripts/agent-env.sh -- zig build test-microarch
node evals/runner.mjs --self-check
```
