#!/usr/bin/env node
import assert from "node:assert/strict";
import { compareMicroarchReports } from "../../scripts/arch-profile.mjs";

const base = {
  benchmarks: [
    { name: "branch/ct_eq_early_mismatch", p50_ns: 45_000, samples_ns: [44900, 45100, 45000, 45050, 44950, 45020, 44980, 45010] },
    { name: "branch/ct_eq_chaotic_mismatch", p50_ns: 45_200, samples_ns: [45100, 45300, 45200, 45250, 45150, 45220, 45180, 45210] },
  ],
};
const cand = {
  benchmarks: [
    { name: "branch/ct_eq_early_mismatch", p50_ns: 45_000, samples_ns: [44900, 45100, 45000, 45050, 44950, 45020, 44980, 45010] },
    { name: "branch/ct_eq_chaotic_mismatch", p50_ns: 78_000, samples_ns: [77500, 78500, 78000, 78200, 77800, 78100, 77900, 78300] },
  ],
};
const cmp = compareMicroarchReports(base, cand, { maxRegressionPct: 8 });
assert.equal(cmp.regressions.some((r) => String(r).includes("branch/ct_eq_chaotic_mismatch")), true);
assert.equal(cmp.derived.length, 1);
assert.equal(cmp.derived[0].name, "invariant/constant_time_eq");
assert.equal(cmp.derived[0].status, "REGRESSED");

// Verify bidirectional constant-time inversion detection (ratio < 0.80)
const inverted = {
  benchmarks: [
    { name: "branch/ct_eq_early_mismatch", p50_ns: 45_000, samples_ns: [44900, 45100, 45000, 45050, 44950, 45020, 44980, 45010] },
    { name: "branch/ct_eq_chaotic_mismatch", p50_ns: 30_000, samples_ns: [29900, 30100, 30000, 30050, 29950, 30020, 29980, 30010] },
  ],
};
const cmpInv = compareMicroarchReports(base, inverted, { maxRegressionPct: 8 });
assert.equal(cmpInv.derived[0].status, "REGRESSED");
