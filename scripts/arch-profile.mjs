#!/usr/bin/env node
/**
 * Architecture-aware microarchitectural profiler & statistical A/B gate for Voltaire.
 *
 * Modes:
 *   static   --binary <path> | --disasm <path> [--cpu apple-m3|znver3|skylake|neoverse-n2]
 *            Measures per-symbol I-cache bytes, cond/indirect branch density, stack spills,
 *            and LLVM-MCA static IPC / RThroughput across architectures, with baseline gating.
 *   xctrace  [--template "CPU Counters"] [--time-limit 5s] -- <cmd...>
 *            Captures non-root Apple Silicon hardware PMU telemetry via `xcrun xctrace`.
 *   compare  <baseline.json> <candidate.json> [--max-regression-pct 8]
 *            Two-sided Mann-Whitney U + 95% deterministic bootstrap CI over raw `samples_ns`
 *            PLUS cache-pressure knee ratios and branch-misprediction penalty ratios.
 */

import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const LLVM_DIRS = [
  "/opt/homebrew/opt/llvm/bin",
  "/opt/homebrew/opt/llvm@20/bin",
  "/opt/homebrew/opt/llvm@22/bin",
  "/opt/homebrew/Cellar/llvm/23.1.6/bin",
  "/opt/homebrew/Cellar/llvm@20/20.1.8/bin",
  "/usr/lib/llvm-20/bin",
  "/usr/lib/llvm-19/bin",
  "/usr/bin",
];

const CPU_PRESETS = {
  "apple-m3": { triple: "aarch64-apple-darwin", mcpu: "apple-m3", arch: "aarch64" },
  "apple-m2": { triple: "aarch64-apple-darwin", mcpu: "apple-m2", arch: "aarch64" },
  znver3: { triple: "x86_64-unknown-linux-gnu", mcpu: "znver3", arch: "x86_64" },
  znver4: { triple: "x86_64-unknown-linux-gnu", mcpu: "znver4", arch: "x86_64" },
  skylake: { triple: "x86_64-unknown-linux-gnu", mcpu: "skylake", arch: "x86_64" },
  "neoverse-n2": { triple: "aarch64-unknown-linux-gnu", mcpu: "neoverse-n2", arch: "aarch64" },
};

export function findTool(name) {
  const which = spawnSync("which", [name], { encoding: "utf8" });
  if (which.status === 0 && which.stdout.trim()) return which.stdout.trim();
  for (const d of LLVM_DIRS) {
    const p = path.join(d, name);
    if (fs.existsSync(p)) return p;
  }
  return null;
}

export function detectArch(lines) {
  let a64 = 0;
  let x86 = 0;
  for (const ln of lines.slice(0, 4000)) {
    if (/\b(?:stp|ldp|adrp|cbz|cbnz|ret|br|blr)\b|,\s*sp\b|\b[xw](?:[0-9]|1[0-9]|2[0-9]|30)\b/.test(ln)) a64 += 1;
    if (/%r(?:sp|bp|ax|bx|cx|dx|di|si|8|9|1[0-5])\b/.test(ln)) x86 += 1;
    if (a64 >= 20 || x86 >= 20) break;
  }
  return a64 > x86 ? "aarch64" : "x86_64";
}

export function parseDisassemblyMetrics(
  lines,
  { arch = "auto", symbolRegex = "keccak|Keccak|Rlp|rlp|Hex|hexTo|Address|secp256k1|constant_time|constantTime|bn254|p256|Abi|microarch|measureCase", maxSymbols = 80 } = {}
) {
  const resolvedArch = arch === "auto" ? detectArch(lines) : arch;
  const pat = new RegExp(symbolRegex);
  const headerRe = /^[0-9a-fA-F]+\s+<(.+)>:$/;
  const insnRe = /^\s*([0-9a-fA-F]+):\s+(.*)$/;
  const symbols = [];
  let cur = null;

  for (const raw of lines) {
    const hm = headerRe.exec(raw);
    if (hm) {
      const sym = hm[1].replace(/^_+/, "");
      if (pat.test(sym)) {
        cur = {
          symbol: sym,
          short_name: sym.split(".").pop().slice(0, 64),
          start_addr: null,
          end_addr: null,
          insns: 0,
          cond_branches: 0,
          indirect_branches: 0,
          calls: 0,
          spills: 0,
          asm_lines: [],
        };
        symbols.push(cur);
      } else {
        cur = null;
      }
      continue;
    }
    if (!cur) continue;
    const im = insnRe.exec(raw);
    if (!im) continue;
    const addr = parseInt(im[1], 16);
    let rest = im[2];
    if (rest.includes("\t")) {
      const parts = rest.split("\t");
      if (parts.length >= 2 && /^[0-9a-fA-F ]+$/.test(parts[0].trim())) {
        rest = parts.slice(1).join(" ");
      } else {
        rest = parts.join(" ");
      }
    }
    const text = rest.replace(/\s+/g, " ").trim();
    if (!text) continue;
    const cleanAsm = text.replace(/\s*(?:<[^>]+>|\/\/.*|;.*$)/g, "").trim();

    if (cur.start_addr === null) cur.start_addr = addr;
    cur.end_addr = addr;
    cur.insns += 1;
    cur.asm_lines.push(cleanAsm);

    if (resolvedArch === "aarch64") {
      if (/^(?:b\.(?:eq|ne|cs|hs|cc|lo|mi|pl|vs|vc|hi|ls|ge|lt|gt|le)|cbz|cbnz|tbz|tbnz)\b/.test(text)) cur.cond_branches += 1;
      if (/^(?:br|blr|braa|brab|blraa|blrab)\b/.test(text)) cur.indirect_branches += 1;
      if (/^(?:bl|blr)\b/.test(text)) cur.calls += 1;
      if (/^(?:stp|str|ldp|ldr)\b.*\[\s*sp\b/.test(text)) cur.spills += 1;
    } else {
      if (/^j(?:e|ne|z|nz|g|ge|l|le|a|ae|b|be|s|ns|o|no|p|np)\b/.test(text)) cur.cond_branches += 1;
      if (/^(?:jmpq?|callq?)\s+\*/.test(text)) cur.indirect_branches += 1;
      if (/^call[ql]?\b/.test(text)) cur.calls += 1;
      if (/^(?:push[ql]?|pop[ql]?)\b|\b(?:mov[ql]?|subq?)\b.*%rsp\b/.test(text)) cur.spills += 1;
    }
  }

  for (const s of symbols) {
    const tail = resolvedArch === "aarch64" ? 4 : 3;
    s.code_bytes = s.start_addr !== null && s.end_addr !== null ? s.end_addr - s.start_addr + tail : s.insns * 4;
    s.icache_lines_64b = Math.ceil(s.code_bytes / 64);
    s.branch_density_pct = s.insns > 0 ? ((s.cond_branches + s.indirect_branches) / s.insns) * 100 : 0;
  }
  symbols.sort((a, b) => b.code_bytes - a.code_bytes || a.symbol.localeCompare(b.symbol));
  return { arch: resolvedArch, symbols: symbols.slice(0, maxSymbols) };
}

function runLlvmMca(mcaBin, asmLines, triple, mcpu) {
  const skipRe =
    /^(?:b(?:\.[a-z]+)?|bl|br|blr|braa|brab|blraa|blrab|cbz|cbnz|tbz|tbnz|adr|adrp|brk|udf|hlt|pac[a-z0-9]*|aut[a-z0-9]*|xpaci|xpacd|mrs|msr|svc|nop|j[a-z]+|call[ql]?|ret[ql]?|endbr64|ud2|int3|syscall)\b/;
  const filtered = [];
  for (const raw of asmLines) {
    const ln = raw.replace(/<[^>]*>/g, "").replace(/(?:;.*$|\/\/.*$)/g, "").trim();
    if (!ln || skipRe.test(ln)) continue;
    if (ln.includes("@PAGE") || ln.includes("@GOT") || ln.includes("%rip") || /,\s*0x[0-9a-fA-F]{5,}/.test(ln)) continue;
    filtered.push(ln);
    if (filtered.length >= 48) break;
  }
  if (filtered.length < 3) return null;
  let proc = spawnSync(
    mcaBin,
    [`-mtriple=${triple}`, `-mcpu=${mcpu}`, "-iterations=100", "--all-views=false", "--summary-view"],
    { input: filtered.join("\n") + "\n", encoding: "utf8", timeout: 15_000 }
  );
  if (proc.status !== 0) {
    const pureRe = /^(?:add|adds|sub|subs|mul|madd|and|orr|eor|lsl|lsr|asr|mov|cmp|cmn|tst|csel|cset|ldr|str|ldp|stp|ldur|stur|mov[ql]?|add[ql]?|sub[ql]?|xor[ql]?|and[ql]?|or[ql]?|lea[ql]?|cmp[ql]?|test[ql]?|shl[ql]?|shr[ql]?|sar[ql]?|imul[ql]?)\b/;
    const pure = filtered.filter((ln) => pureRe.test(ln));
    if (pure.length < 3) return null;
    proc = spawnSync(
      mcaBin,
      [`-mtriple=${triple}`, `-mcpu=${mcpu}`, "-iterations=100", "--all-views=false", "--summary-view"],
      { input: pure.join("\n") + "\n", encoding: "utf8", timeout: 15_000 }
    );
    if (proc.status !== 0) return null;
  }
  const out = {};
  for (const [k, re] of [
    ["ipc", /IPC:\s+([0-9.]+)/],
    ["uops_per_cycle", /uOps Per Cycle:\s+([0-9.]+)/],
    ["block_rthroughput", /Block RThroughput:\s+([0-9.]+)/],
  ]) {
    const m = re.exec(proc.stdout);
    if (m) out[k] = Number(m[1]);
  }
  return Object.keys(out).length > 0 ? out : null;
}

export function checkStaticBaseline(cur, base, maxGrowthPct = 10.0) {
  const regs = [];
  if (base.total_code_bytes > 0) {
    const growth = ((cur.total_code_bytes - base.total_code_bytes) / base.total_code_bytes) * 100;
    if (growth > maxGrowthPct) {
      regs.push(`I-cache footprint grew +${growth.toFixed(1)}% (${base.total_code_bytes}B -> ${cur.total_code_bytes}B, limit +${maxGrowthPct}%)`);
    }
  }
  const baseMap = new Map((base.symbols || []).map((s) => [s.symbol, s]));
  for (const s of cur.symbols || []) {
    const prev = baseMap.get(s.symbol);
    if (!prev) continue;
    if (s.spills > (prev.spills || 0) + 2) {
      regs.push(`spill regression in ${s.short_name}: ${prev.spills} -> ${s.spills}`);
    }
    if (s.indirect_branches > (prev.indirect_branches || 0)) {
      regs.push(`indirect branch regression in ${s.short_name}: ${prev.indirect_branches} -> ${s.indirect_branches}`);
    }
  }
  return regs;
}

function erfc(x) {
  // Abramowitz & Stegun 7.1.26 rational approximation (max error 1.5e-7)
  const z = Math.abs(x);
  const t = 1 / (1 + 0.5 * z);
  const ans =
    t *
    Math.exp(
      -z * z -
        1.26551223 +
        t *
          (1.00002368 +
            t *
              (0.37409196 +
                t *
                  (0.09678418 +
                    t *
                      (-0.18628806 +
                        t *
                          (0.27886807 +
                            t * (-1.13520398 + t * (1.48851587 + t * (-0.82215223 + t * 0.17087277))))))))
    );
  return x >= 0 ? ans : 2 - ans;
}

export function mannWhitneyUPValue(xs, ys) {
  const n1 = xs.length;
  const n2 = ys.length;
  if (n1 === 0 || n2 === 0) return 1.0;
  const combined = [
    ...xs.map((v) => ({ v, g: 0 })),
    ...ys.map((v) => ({ v, g: 1 })),
  ].sort((a, b) => a.v - b.v);
  const n = n1 + n2;
  let rankSumX = 0;
  let tieTerm = 0;
  for (let i = 0; i < n; ) {
    let j = i + 1;
    while (j < n && combined[j].v === combined[i].v) j += 1;
    const cnt = j - i;
    const avgRank = 0.5 * (i + 1 + j);
    let xCount = 0;
    for (let k = i; k < j; k += 1) if (combined[k].g === 0) xCount += 1;
    rankSumX += xCount * avgRank;
    if (cnt > 1) tieTerm += cnt * (cnt * cnt - 1);
    i = j;
  }
  const u1 = rankSumX - (n1 * (n1 + 1)) / 2;
  const meanU = (n1 * n2) / 2;
  const varU = (n1 * n2 / 12) * (n + 1 - (n > 1 ? tieTerm / (n * (n - 1)) : 0));
  if (varU <= 0) return 1.0;
  const z = Math.max(0, Math.abs(u1 - meanU) - 0.5) / Math.sqrt(varU);
  return Math.max(0, Math.min(1, erfc(z / Math.SQRT2)));
}

export function bootstrapMedianCiPct(base, cand, resamples = 1000) {
  if (!base.length || !cand.length) return [0, 0];
  let seed = 0x5eed1234;
  const nextRand = () => {
    seed = (seed + 0x6d2b79f5) | 0;
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  const med = (arr) => {
    const m = arr.length >> 1;
    return arr.length % 2 ? arr[m] : 0.5 * (arr[m - 1] + arr[m]);
  };
  const deltas = [];
  for (let r = 0; r < resamples; r += 1) {
    const b = Array.from({ length: base.length }, () => base[Math.floor(nextRand() * base.length)]).sort((x, y) => x - y);
    const c = Array.from({ length: cand.length }, () => cand[Math.floor(nextRand() * cand.length)]).sort((x, y) => x - y);
    const bm = med(b);
    const cm = med(c);
    deltas.push(bm > 0 ? ((cm / bm) - 1) * 100 : 0);
  }
  deltas.sort((x, y) => x - y);
  return [deltas[Math.floor(0.025 * (deltas.length - 1))], deltas[Math.ceil(0.975 * (deltas.length - 1))]];
}

const VOLTAIRE_DERIVED_PAIRS = [
  { name: "knee/pointer_chase_4mb_vs_16kb", kind: "cache_knee", base: "cache/pointer_chase_16kb", stress: "cache/pointer_chase_4mb" },
  { name: "knee/keccak_l3_vs_l1", kind: "cache_knee", base: "cache/keccak_slots_l1_64", stress: "cache/keccak_slots_l3_65536" },
  { name: "penalty/rlp_decode_branch", kind: "branch_penalty", base: "branch/rlp_decode_predictable", stress: "branch/rlp_decode_chaotic" },
  { name: "penalty/hex_parse_branch", kind: "branch_penalty", base: "branch/hex_parse_predictable", stress: "branch/hex_parse_chaotic" },
  { name: "invariant/constant_time_eq", kind: "side_channel", base: "branch/ct_eq_early_mismatch", stress: "branch/ct_eq_chaotic_mismatch" },
  { name: "invariant/constant_time_u256_lte", kind: "side_channel", base: "branch/ct_u256_lte_predictable", stress: "branch/ct_u256_lte_chaotic" },
];

export const compareZevmBenchReports = compareMicroarchReports;

export function compareMicroarchReports(base, cand, { maxRegressionPct = 8.0, maxRatioRegressionPct = 15.0, alpha = 0.05 } = {}) {
  const bMap = new Map((base.benchmarks || []).map((b) => [b.name, b]));
  const cMap = new Map((cand.benchmarks || []).map((b) => [b.name, b]));
  const rows = [];
  const regressions = [];
  for (const [name, br] of bMap.entries()) {
    const cr = cMap.get(name);
    if (!cr) continue;
    const bm = Number(br.p50_ns);
    const cm = Number(cr.p50_ns);
    const deltaPct = bm > 0 ? ((cm - bm) / bm) * 100 : 0;
    const bs = Array.isArray(br.samples_ns) ? br.samples_ns.map(Number) : [];
    const cs = Array.isArray(cr.samples_ns) ? cr.samples_ns.map(Number) : [];
    const pval = bs.length && cs.length ? mannWhitneyUPValue(bs, cs) : null;
    const [ciLo, ciHi] = bs.length && cs.length ? bootstrapMedianCiPct(bs, cs) : [null, null];
    const reg = deltaPct > maxRegressionPct && (pval === null || pval < alpha) && (ciLo === null || ciLo > 0);
    const imp = deltaPct < -3.0 && (pval === null || pval < alpha) && (ciHi === null || ciHi < 0);
    const status = reg ? "REGRESSED" : imp ? "IMPROVED" : "UNCHANGED";
    if (reg) regressions.push(`${name}: ${bm.toFixed(1)} -> ${cm.toFixed(1)} ns (${deltaPct >= 0 ? "+" : ""}${deltaPct.toFixed(1)}%, p=${pval?.toFixed(4) ?? "n/a"})`);
    rows.push({ name, base_ns: bm, cand_ns: cm, delta_pct: deltaPct, p_value: pval, ci_low_pct: ciLo, ci_high_pct: ciHi, status });
  }
  const derived = [];
  for (const dp of VOLTAIRE_DERIVED_PAIRS) {
    const bb = bMap.get(dp.base);
    const bs = bMap.get(dp.stress);
    const cb = cMap.get(dp.base);
    const cs = cMap.get(dp.stress);
    if (!bb || !bs || !cb || !cs) continue;
    const bratio = bs.p50_ns / bb.p50_ns;
    const cratio = cs.p50_ns / cb.p50_ns;
    const rdelta = bratio > 0 ? ((cratio - bratio) / bratio) * 100 : 0;
    const reg =
      dp.kind === "side_channel"
        ? cratio > 1.25 || cratio < 0.8
        : rdelta > maxRatioRegressionPct && cratio > 1.2;
    if (reg) regressions.push(`derived ${dp.name}: ${bratio.toFixed(2)}x -> ${cratio.toFixed(2)}x (${rdelta >= 0 ? "+" : ""}${rdelta.toFixed(1)}%)`);
    derived.push({ name: dp.name, kind: dp.kind, base_ratio: bratio, cand_ratio: cratio, delta_pct: rdelta, status: reg ? "REGRESSED" : "OK" });
  }
  return { rows, derived, regressions };
}

function main() {
  const argv = process.argv.slice(2);
  const cmd = argv[0];
  if (!cmd || cmd === "--help" || cmd === "-h") {
    console.log("Usage: node scripts/arch-profile.mjs <static|xctrace|compare> [options]");
    process.exit(0);
  }

  if (cmd === "static") {
    let binary = null;
    let disasm = null;
    let arch = "auto";
    let cpu = null;
    let symbolRegex = "keccak|Keccak|Rlp|rlp|Hex|hexTo|Address|secp256k1|constant_time|constantTime|bn254|p256|Abi|microarch|measureCase";
    let noMca = false;
    let jsonOut = null;
    let writeBaseline = null;
    let baseline = null;
    let maxGrowth = 10.0;
    for (let i = 1; i < argv.length; i += 1) {
      const a = argv[i];
      if (a === "--binary") binary = argv[++i];
      else if (a === "--disasm") disasm = argv[++i];
      else if (a === "--arch") arch = argv[++i];
      else if (a === "--cpu") cpu = argv[++i];
      else if (a === "--symbol-regex") symbolRegex = argv[++i];
      else if (a === "--no-mca") noMca = true;
      else if (a === "--json-out") jsonOut = argv[++i];
      else if (a === "--write-baseline") writeBaseline = argv[++i];
      else if (a === "--baseline") baseline = argv[++i];
      else if (a === "--max-icache-growth-pct") maxGrowth = Number(argv[++i]);
    }
    let lines = [];
    if (disasm) {
      lines = fs.readFileSync(disasm, "utf8").split("\n");
    } else if (binary) {
      const objdump = findTool("llvm-objdump") || findTool("objdump");
      if (!objdump) {
        console.error("error: neither llvm-objdump nor objdump found");
        process.exit(2);
      }
      const p = spawnSync(objdump, ["-d", "--no-show-raw-insn", binary], { encoding: "utf8", maxBuffer: 128 * 1024 * 1024 });
      if (p.status !== 0) {
        console.error(`error: objdump failed: ${p.stderr}`);
        process.exit(2);
      }
      lines = p.stdout.split("\n");
    } else {
      console.error("error: pass --binary or --disasm");
      process.exit(2);
    }

    const parsed = parseDisassemblyMetrics(lines, { arch, symbolRegex });
    const preset = CPU_PRESETS[cpu] || CPU_PRESETS[parsed.arch === "aarch64" ? "apple-m3" : "znver3"];
    const mcaBin = noMca ? null : findTool("llvm-mca");
    let mcaCount = 0;
    for (const sym of parsed.symbols) {
      sym.mca = mcaBin && preset.arch === parsed.arch && mcaCount < 15 ? runLlvmMca(mcaBin, sym.asm_lines, preset.triple, preset.mcpu) : null;
      if (sym.mca) mcaCount += 1;
      delete sym.asm_lines;
    }
    const totalBytes = parsed.symbols.reduce((a, s) => a + s.code_bytes, 0);
    const payload = {
      schema_version: "arch-profile-static.v1",
      arch: parsed.arch,
      target_cpu: preset.mcpu,
      mca_enabled: mcaCount > 0,
      symbol_count: parsed.symbols.length,
      total_code_bytes: totalBytes,
      total_icache_lines_64b: Math.ceil(totalBytes / 64),
      total_spills: parsed.symbols.reduce((a, s) => a + s.spills, 0),
      total_indirect_branches: parsed.symbols.reduce((a, s) => a + s.indirect_branches, 0),
      symbols: parsed.symbols,
    };
    console.log(
      `arch-profile static: arch=${payload.arch} cpu=${payload.target_cpu} symbols=${payload.symbol_count} icache=${payload.total_code_bytes}B (${payload.total_icache_lines_64b}x64B) spills=${payload.total_spills} indirect_br=${payload.total_indirect_branches} mca=${mcaCount}`
    );
    if (jsonOut) {
      fs.mkdirSync(path.dirname(jsonOut), { recursive: true });
      fs.writeFileSync(jsonOut, JSON.stringify(payload, null, 2) + "\n");
    }
    if (writeBaseline) {
      fs.mkdirSync(path.dirname(writeBaseline), { recursive: true });
      fs.writeFileSync(writeBaseline, JSON.stringify(payload, null, 2) + "\n");
    }
    if (baseline) {
      const base = JSON.parse(fs.readFileSync(baseline, "utf8"));
      const regs = checkStaticBaseline(payload, base, maxGrowth);
      if (regs.length > 0) {
        for (const r of regs) console.error(`REGRESSION: ${r}`);
        process.exit(1);
      }
      console.log(`static baseline gate PASSED (${baseline})`);
    }
    return;
  }

  if (cmd === "xctrace") {
    let template = "CPU Counters";
    let timeLimit = "5s";
    let jsonOut = null;
    let idx = 1;
    while (idx < argv.length && argv[idx] !== "--") {
      if (argv[idx] === "--template") template = argv[++idx];
      else if (argv[idx] === "--time-limit") timeLimit = argv[++idx];
      else if (argv[idx] === "--json-out") jsonOut = argv[++idx];
      idx += 1;
    }
    const targetCmd = argv[idx] === "--" ? argv.slice(idx + 1) : argv.slice(idx);
    const td = fs.mkdtempSync(path.join(os.tmpdir(), "voltaire-xctrace-"));
    try {
      const tracePath = path.join(td, "capture.trace");
      const rec = spawnSync("xcrun", ["xctrace", "record", "--template", template, "--time-limit", timeLimit, "--output", tracePath, "--launch", "--", ...targetCmd], { encoding: "utf8" });
      if (rec.status !== 0) {
        console.error(rec.stderr);
        process.exit(2);
      }
      const toc = spawnSync("xcrun", ["xctrace", "export", "--input", tracePath, "--toc"], { encoding: "utf8" });
      const schemas = [...(toc.stdout || "").matchAll(/schema="([^"]+)"/g)].map((m) => m[1]);
      const report = { schema_version: "arch-profile-xctrace.v1", template, command: targetCmd, schemas };
      console.log(JSON.stringify(report, null, 2));
      if (jsonOut) fs.writeFileSync(jsonOut, JSON.stringify(report, null, 2) + "\n");
    } finally {
      fs.rmSync(td, { recursive: true, force: true });
    }
    return;
  }

  if (cmd === "compare") {
    const basePath = argv[1];
    const candPath = argv[2];
    let maxReg = 8.0;
    let maxRatioReg = 15.0;
    for (let i = 3; i < argv.length; i += 1) {
      if (argv[i] === "--max-regression-pct") maxReg = Number(argv[++i]);
      else if (argv[i] === "--max-ratio-regression-pct") maxRatioReg = Number(argv[++i]);
    }
    const base = JSON.parse(fs.readFileSync(basePath, "utf8"));
    const cand = JSON.parse(fs.readFileSync(candPath, "utf8"));
    const res = compareMicroarchReports(base, cand, { maxRegressionPct: maxReg, maxRatioRegressionPct: maxRatioReg });
    for (const r of res.rows) {
      console.log(`${r.name.padEnd(40)} ${r.base_ns.toFixed(1).padStart(10)} -> ${r.cand_ns.toFixed(1).padStart(10)} ns (${r.delta_pct >= 0 ? "+" : ""}${r.delta_pct.toFixed(1)}%, p=${r.p_value?.toFixed(4) ?? "n/a"}) [${r.status}]`);
    }
    for (const d of res.derived) {
      console.log(`DERIVED ${d.name.padEnd(36)} ${d.base_ratio.toFixed(2)}x -> ${d.cand_ratio.toFixed(2)}x (${d.delta_pct >= 0 ? "+" : ""}${d.delta_pct.toFixed(1)}%) [${d.status}]`);
    }
    if (res.regressions.length > 0) {
      for (const reg of res.regressions) console.error(`CONFIRMED REGRESSION: ${reg}`);
      process.exit(1);
    }
    return;
  }
  console.error(`unknown subcommand: ${cmd}`);
  process.exit(2);
}

if (import.meta.url === `file://${process.argv[1]}`) {
  main();
}
