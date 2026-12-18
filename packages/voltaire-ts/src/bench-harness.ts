/**
 * Shared lightweight benchmark harness for Voltaire TypeScript/Effect suites.
 *
 * Uses calibrated batches with high-resolution nanosecond timing, prints a
 * concise human table, and emits `SMTHRS_BENCH_JSON:` for Smithers `Bench`
 * targets (caching, summaries, and `--compare` delta tables).
 */

export interface BenchMetric {
	name: string;
	unit: "ns/op";
	value: number;
	lowerIsBetter: true;
	meanNs: number;
	medianNs: number;
	minNs: number;
	maxNs: number;
	p75Ns: number;
	p99Ns: number;
	opsPerSec: number;
	samples: number;
}

const nowNs = (): number => {
	const bunNs = (globalThis as { Bun?: { nanoseconds?: () => number } }).Bun
		?.nanoseconds;
	if (typeof bunNs === "function") return bunNs();
	return performance.now() * 1_000_000;
};

const detectRuntime = (): string => {
	if (typeof (globalThis as { Bun?: unknown }).Bun !== "undefined") {
		return "bun";
	}
	if (typeof process !== "undefined" && process.versions?.node) {
		return `node-${process.versions.node}`;
	}
	return "unknown";
};

const percentile = (sorted: number[], p: number): number => {
	if (sorted.length === 0) return 0;
	const idx = Math.min(
		sorted.length - 1,
		Math.max(0, Math.ceil((p / 100) * sorted.length) - 1),
	);
	return sorted[idx] ?? 0;
};

export interface BenchCase {
	name: string;
	fn: () => unknown;
}

async function runBatch(
	fn: () => unknown,
	isAsync: boolean,
	batch: number,
): Promise<number> {
	let sink: unknown;
	const t0 = nowNs();
	if (isAsync) {
		for (let j = 0; j < batch; j += 1) sink = await fn();
	} else {
		for (let j = 0; j < batch; j += 1) sink = fn();
	}
	void sink;
	return (nowNs() - t0) / batch;
}

async function calibrateBatch(
	fn: () => unknown,
	isAsync: boolean,
	targetNs: number,
): Promise<number> {
	let sink: unknown;
	const calStart = nowNs();
	let calIters = 0;
	const maxIters = isAsync ? 5000 : 200_000;
	while (nowNs() - calStart < targetNs && calIters < maxIters) {
		sink = isAsync ? await fn() : fn();
		calIters += 1;
	}
	void sink;
	return Math.max(1, Math.floor(calIters / 2));
}

async function runSingleCase(
	c: BenchCase,
	samples: number,
	targetNs: number,
): Promise<BenchMetric> {
	let sink: unknown;
	for (let i = 0; i < 50; i += 1) {
		const r = c.fn();
		sink = r instanceof Promise ? await r : r;
	}
	const probe = c.fn();
	const isAsync = probe instanceof Promise;
	sink = isAsync ? await probe : probe;
	void sink;

	const batch = await calibrateBatch(c.fn, isAsync, targetNs);
	const times: number[] = [];
	for (let s = 0; s < samples; s += 1) {
		times.push(await runBatch(c.fn, isAsync, batch));
	}

	const sorted = [...times].sort((a, b) => a - b);
	const meanNs = times.reduce((a, b) => a + b, 0) / times.length;
	return {
		name: c.name,
		unit: "ns/op",
		value: Number(meanNs.toFixed(3)),
		lowerIsBetter: true,
		meanNs: Number(meanNs.toFixed(3)),
		medianNs: Number(percentile(sorted, 50).toFixed(3)),
		minNs: Number((sorted[0] ?? 0).toFixed(3)),
		maxNs: Number((sorted[sorted.length - 1] ?? 0).toFixed(3)),
		p75Ns: Number(percentile(sorted, 75).toFixed(3)),
		p99Ns: Number(percentile(sorted, 99).toFixed(3)),
		opsPerSec: meanNs > 0 ? Math.round(1_000_000_000 / meanNs) : 0,
		samples,
	};
}

export async function runBenchSuite(
	suite: string,
	cases: readonly BenchCase[],
	options: { samples?: number; sampleTargetMs?: number } = {},
): Promise<BenchMetric[]> {
	const samples = options.samples ?? 15;
	const targetNs = (options.sampleTargetMs ?? 2) * 1_000_000;
	const metrics: BenchMetric[] = [];
	for (const c of cases) {
		metrics.push(await runSingleCase(c, samples, targetNs));
	}
	const report = { suite, runtime: detectRuntime(), metrics };
	process.stdout.write(`SMTHRS_BENCH_JSON:${JSON.stringify(report)}\n`);
	return metrics;
}
