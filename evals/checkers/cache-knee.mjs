#!/usr/bin/env node
import assert from "node:assert/strict";
import { compareMicroarchReports } from "../../scripts/arch-profile.mjs";

const base = {
  benchmarks: [
    { name: "cache/keccak_slots_l1_64", p50_ns: 60_000, samples_ns: [59800, 60100, 59900, 60000, 60200, 59900, 60100, 60050] },
    { name: "cache/keccak_slots_l3_65536", p50_ns: 95_000, samples_ns: [94800, 95100, 94900, 95000, 95200, 94900, 95100, 95050] },
  ],
};
const cand = {
  benchmarks: [
    { name: "cache/keccak_slots_l1_64", p50_ns: 60_100, samples_ns: [59900, 60200, 60000, 60100, 60200, 60000, 60150, 60050] },
    { name: "cache/keccak_slots_l3_65536", p50_ns: 145_000, samples_ns: [144000, 146000, 145000, 145500, 144500, 145800, 145200, 144900] },
  ],
};
const cmp = compareMicroarchReports(base, cand, { maxRegressionPct: 8 });
assert.equal(cmp.regressions.some((r) => String(r).includes("cache/keccak_slots_l3_65536")), true);
assert.equal(cmp.derived.length, 1);
assert.equal(cmp.derived[0].name, "knee/keccak_l3_vs_l1");
assert.equal(cmp.derived[0].status, "REGRESSED");
assert.equal(cmp.regressions.some((r) => String(r).includes("derived knee/keccak_l3_vs_l1")), true);
