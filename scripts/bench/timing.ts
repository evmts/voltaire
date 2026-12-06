/**
 * Warm-phase timing with interleaved rounds.
 *
 * One timed op = run every input of one bench batch (batches rotate). Each
 * implementation is warmed up, its inner-iteration count fixed, and then
 * samples are collected in rounds A,B,C,A,B,C,… so drift (thermal, GC, other
 * tenants) lands on every implementation equally instead of on whichever ran
 * last.
 *
 * Iteration plan:
 * - `quick`: fully deterministic: 3 warmup ops, inner = max(1, floor(64 / batch))
 *   (1 when the impl has a per-sample hook), 15 rounds.
 * - full: time-bounded warmup (>=10 ops, ~40 ms, <=5000 ops), inner calibrated so
 *   one sample takes ~400 µs (<=20000), 40 rounds.
 */

import { summarize } from "./stats.ts";
import { type AnyWorkload, type Impl, isAvailable, type Stats } from "./types.ts";

export interface Plan {
	quick: boolean;
	rounds: number;
}

export function planFor(quick: boolean, roundsOverride?: number): Plan {
	return { quick, rounds: roundsOverride ?? (quick ? 15 : 40) };
}

export interface TimedOp {
	impl: Impl<unknown>;
	isAsync: boolean;
	op: () => unknown;
}

let sink: unknown = null;
export function sinkValue(): unknown {
	return sink;
}

/** Build the timed op for an impl. Detects async impls by probing one call. */
export async function makeOp(w: AnyWorkload, impl: Impl<unknown>): Promise<TimedOp> {
	const probe = impl.run(w.bench[0][0]);
	const isAsync = probe instanceof Promise;
	if (isAsync) await probe;
	let cursor = 0;
	const next = () => {
		const batch = w.bench[cursor];
		cursor = (cursor + 1) % w.bench.length;
		return batch;
	};
	const op = isAsync
		? async () => {
				let last: unknown = null;
				for (const x of next()) last = await impl.run(x);
				return last;
			}
		: () => {
				let last: unknown = null;
				for (const x of next()) last = impl.run(x);
				return last;
			};
	return { impl, isAsync, op };
}

/** Time `inner` consecutive ops; returns ns per op. */
export async function sampleNs(t: TimedOp, inner: number): Promise<number> {
	t.impl.beforeSample?.();
	if (t.isAsync) {
		const t0 = Bun.nanoseconds();
		for (let i = 0; i < inner; i++) sink = await t.op();
		return (Bun.nanoseconds() - t0) / inner;
	}
	const t0 = Bun.nanoseconds();
	for (let i = 0; i < inner; i++) sink = t.op();
	return (Bun.nanoseconds() - t0) / inner;
}

async function warmupAndCalibrate(t: TimedOp, batchLen: number, plan: Plan): Promise<number> {
	if (plan.quick) {
		for (let i = 0; i < 3; i++) await sampleNs(t, 1);
		return t.impl.beforeSample ? 1 : Math.max(1, Math.floor(64 / batchLen));
	}
	const start = Bun.nanoseconds();
	let runs = 0;
	while (runs < 10 || (Bun.nanoseconds() - start < 40_000_000 && runs < 5_000)) {
		await sampleNs(t, 1);
		runs++;
	}
	if (t.impl.beforeSample) return 1;
	const cal = Bun.nanoseconds();
	let ops = 0;
	while (Bun.nanoseconds() - cal < 5_000_000 && ops < 10_000) {
		await sampleNs(t, 1);
		ops++;
	}
	const perOp = Math.max(1, (Bun.nanoseconds() - cal) / ops);
	return Math.max(1, Math.min(20_000, Math.ceil(400_000 / perOp)));
}

export interface WarmResult {
	impl: Impl<unknown>;
	inner: number;
	stats: Stats;
}

export async function measureWarm(w: AnyWorkload, plan: Plan): Promise<WarmResult[]> {
	const impls = w.impls.filter(isAvailable);
	const ops: TimedOp[] = [];
	for (const impl of impls) ops.push(await makeOp(w, impl));
	const inner: number[] = [];
	for (const t of ops) inner.push(await warmupAndCalibrate(t, w.bench[0].length, plan));
	const samples: number[][] = ops.map(() => []);
	for (let r = 0; r < plan.rounds; r++) {
		for (let i = 0; i < ops.length; i++) samples[i].push(await sampleNs(ops[i], inner[i]));
	}
	return ops.map((t, i) => ({ impl: t.impl, inner: inner[i], stats: summarize(samples[i]) }));
}
