/**
 * Sample statistics, mirroring Guillotine `bench/stats.zig`:
 * - median averages the two central observations for even N
 * - p95/p99 use nearest rank: sorted[ceil(N * p / 100) - 1]
 * - Q1/Q3 are medians of the lower/upper halves (the central element is
 *   excluded from both halves for odd N); IQR = Q3 - Q1
 * - MAD is the median absolute deviation from the median
 * - stddev is Bessel-corrected (0 for N = 1)
 */

import type { Stats } from "./types.ts";

function sortedMedian(sorted: readonly number[], lo: number, hi: number): number {
	const n = hi - lo;
	const mid = lo + (n >> 1);
	return n % 2 === 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid];
}

export function nearestRank(sorted: readonly number[], pct: number): number {
	const idx = Math.ceil((sorted.length * pct) / 100) - 1;
	return sorted[Math.min(Math.max(idx, 0), sorted.length - 1)];
}

export function summarize(samples: readonly number[]): Stats {
	const n = samples.length;
	if (n === 0) throw new Error("summarize: no samples");
	for (const s of samples) {
		if (!Number.isFinite(s) || s < 0) throw new Error(`summarize: invalid sample ${s}`);
	}
	const sorted = [...samples].sort((a, b) => a - b);
	const mean = sorted.reduce((acc, v) => acc + v, 0) / n;
	const median = sortedMedian(sorted, 0, n);
	const half = n >> 1;
	const q1 = half === 0 ? median : sortedMedian(sorted, 0, half);
	const upper = n % 2 === 0 ? half : half + 1;
	const q3 = upper >= n ? median : sortedMedian(sorted, upper, n);
	const devs = sorted.map((v) => Math.abs(v - median)).sort((a, b) => a - b);
	const sq = sorted.reduce((acc, v) => acc + (v - mean) * (v - mean), 0);
	return {
		samples: n,
		minNs: sorted[0],
		maxNs: sorted[n - 1],
		meanNs: mean,
		medianNs: median,
		p95Ns: nearestRank(sorted, 95),
		p99Ns: nearestRank(sorted, 99),
		q1Ns: q1,
		q3Ns: q3,
		iqrNs: q3 - q1,
		madNs: sortedMedian(devs, 0, n),
		stddevNs: n > 1 ? Math.sqrt(sq / (n - 1)) : 0,
	};
}
