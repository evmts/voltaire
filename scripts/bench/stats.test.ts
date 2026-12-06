import { describe, expect, test } from "bun:test";
import { nearestRank, summarize } from "./stats.ts";

describe("summarize", () => {
	test("even N: averaged median, nearest-rank p95/p99, half-split IQR, MAD, Bessel stddev (Guillotine stats.zig vector)", () => {
		const s = summarize([40, 10, 30, 20]);
		expect(s.samples).toBe(4);
		expect(s.minNs).toBe(10);
		expect(s.maxNs).toBe(40);
		expect(s.meanNs).toBe(25);
		expect(s.medianNs).toBe(25);
		expect(s.p95Ns).toBe(40);
		expect(s.p99Ns).toBe(40);
		expect(s.q1Ns).toBe(15); // median(10, 20)
		expect(s.q3Ns).toBe(35); // median(30, 40)
		expect(s.iqrNs).toBe(20);
		expect(s.madNs).toBe(10); // |dev| = 5, 5, 15, 15
		// sqrt(((15² + 5² + 5² + 15²) / 3)) = sqrt(500 / 3)
		expect(s.stddevNs).toBeCloseTo(Math.sqrt(500 / 3), 12);
	});

	test("odd N excludes the central element from both quartile halves", () => {
		const s = summarize([9, 1, 8, 2, 7, 3, 6, 4, 5]);
		expect(s.medianNs).toBe(5);
		expect(s.q1Ns).toBe(2.5); // median(1, 2, 3, 4)
		expect(s.q3Ns).toBe(7.5); // median(6, 7, 8, 9)
		expect(s.iqrNs).toBe(5);
		expect(s.p95Ns).toBe(9); // ceil(9 * 0.95) = 9th
		expect(s.p99Ns).toBe(9);
	});

	test("1..100: nearest rank picks the 95th / 99th observation", () => {
		const s = summarize(Array.from({ length: 100 }, (_, i) => 100 - i));
		expect(s.medianNs).toBe(50.5);
		expect(s.p95Ns).toBe(95);
		expect(s.p99Ns).toBe(99);
		expect(s.q1Ns).toBe(25.5);
		expect(s.q3Ns).toBe(75.5);
		expect(s.iqrNs).toBe(50);
		expect(s.meanNs).toBe(50.5);
	});

	test("1..200: p99 is the 198th observation, not the max", () => {
		const s = summarize(Array.from({ length: 200 }, (_, i) => i + 1));
		expect(s.p95Ns).toBe(190);
		expect(s.p99Ns).toBe(198);
		expect(s.maxNs).toBe(200);
	});

	test("one outlier moves max/stddev but not median/MAD/IQR", () => {
		const s = summarize([100, 101, 100, 99, 100, 101, 50_000]);
		expect(s.medianNs).toBe(100);
		expect(s.madNs).toBe(1);
		// sorted [99, 100, 100 | 100 | 101, 101, 50000]
		expect(s.q1Ns).toBe(100);
		expect(s.q3Ns).toBe(101);
		expect(s.iqrNs).toBe(1);
		expect(s.maxNs).toBe(50_000);
		expect(s.stddevNs).toBeGreaterThan(18_000);
	});

	test("single sample and constant samples have zero dispersion", () => {
		const one = summarize([7]);
		expect([one.medianNs, one.p95Ns, one.p99Ns, one.q1Ns, one.q3Ns]).toEqual([7, 7, 7, 7, 7]);
		expect([one.iqrNs, one.madNs, one.stddevNs]).toEqual([0, 0, 0]);
		const c = summarize([5, 5, 5, 5, 5]);
		expect([c.iqrNs, c.madNs, c.stddevNs]).toEqual([0, 0, 0]);
	});

	test("rejects empty, negative and non-finite samples", () => {
		expect(() => summarize([])).toThrow("no samples");
		expect(() => summarize([1, -1])).toThrow("invalid sample");
		expect(() => summarize([1, Number.NaN])).toThrow("invalid sample");
		expect(() => summarize([Number.POSITIVE_INFINITY])).toThrow("invalid sample");
	});

	test("does not mutate the caller's samples", () => {
		const xs = [3, 1, 2];
		summarize(xs);
		expect(xs).toEqual([3, 1, 2]);
	});
});

describe("nearestRank", () => {
	test("rank = ceil(N * p / 100), clamped to [1, N]", () => {
		const sorted = [10, 20, 30, 40, 50];
		expect(nearestRank(sorted, 0)).toBe(10);
		expect(nearestRank(sorted, 20)).toBe(10);
		expect(nearestRank(sorted, 21)).toBe(20);
		expect(nearestRank(sorted, 50)).toBe(30);
		expect(nearestRank(sorted, 100)).toBe(50);
	});
});
