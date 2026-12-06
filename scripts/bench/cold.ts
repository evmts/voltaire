/**
 * Cold phase: wall time of the FIRST timed op of an implementation in a fresh
 * Bun process. The child loads only that implementation family, builds the
 * workload fixtures (untimed; fixtures use Voltaire TS helpers, so code shared
 * with fixture setup may already be JIT-warm), then times one op over bench
 * batch 0. Rounds interleave (round r: every workload × impl) like the warm phase.
 */

import { summarize } from "./stats.ts";
import type { AnyWorkload, Impl, ImplKey, Stats } from "./types.ts";
import { isAvailable } from "./types.ts";

export const COLD_PREFIX = "COLD_NS ";

export async function coldOnce(w: AnyWorkload, impl: Impl<unknown>): Promise<number> {
	const batch = w.bench[0];
	const t0 = Bun.nanoseconds();
	let last: unknown = null;
	for (const x of batch) {
		last = impl.run(x);
		if (last instanceof Promise) last = await last;
	}
	const dt = Bun.nanoseconds() - t0;
	if (last === Symbol.for("never")) throw new Error("unreachable sink");
	return dt;
}

function spawnChild(script: string, workloadId: string, key: ImplKey): number {
	const proc = Bun.spawnSync([process.execPath, script, `--cold-child=${workloadId}:${key}`], {
		stdout: "pipe",
		stderr: "pipe",
	});
	const out = proc.stdout.toString();
	const line = out.split("\n").find((l) => l.startsWith(COLD_PREFIX));
	if (proc.exitCode !== 0 || !line) {
		throw new Error(`cold child ${workloadId}:${key} failed (exit ${proc.exitCode}): ${proc.stderr.toString().slice(-600)}`);
	}
	const ns = Number(line.slice(COLD_PREFIX.length));
	if (!Number.isFinite(ns) || ns <= 0) throw new Error(`cold child ${workloadId}:${key} printed invalid value ${line}`);
	return ns;
}

/** Returns stats keyed by `${workloadId}:${implKey}`. */
export function measureCold(script: string, workloads: AnyWorkload[], rounds: number): Map<string, Stats> {
	const samples = new Map<string, number[]>();
	for (let r = 0; r < rounds; r++) {
		for (const w of workloads) {
			for (const s of w.impls) {
				if (!isAvailable(s)) continue;
				const id = `${w.id}:${s.key}`;
				const arr = samples.get(id) ?? [];
				arr.push(spawnChild(script, w.id, s.key));
				samples.set(id, arr);
			}
		}
	}
	return new Map([...samples].map(([k, v]) => [k, summarize(v)]));
}
