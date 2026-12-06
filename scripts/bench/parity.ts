/**
 * Zero-tolerance differential parity gate.
 *
 * Every available implementation of every workload runs over the workload's
 * whole corpus. Outputs are canonicalized to bytes and grouped per input; a
 * single input with more than one distinct outcome is a mismatch. An outcome is
 * either the canonical bytes or "threw". All-impls-throw is agreement (shared
 * rejection of an input); some-impls-throw is a mismatch. Workloads with fewer
 * than two available implementations fail: parity is unprovable.
 */

import { toHex } from "./canon.ts";
import { type AnyWorkload, type Impl, type ImplKey, isAvailable } from "./types.ts";

export interface OutcomeGroup {
	impls: string[];
	/** Canonical hex, or `threw: <message>` of the first impl in the group. */
	output: string;
}

export interface Mismatch {
	workload: string;
	index: number;
	input: string;
	groups: OutcomeGroup[];
	culprits: string[];
}

export interface ParityReport {
	workloads: number;
	implementations: number;
	vectorsCompared: number;
	outputsCompared: number;
	mismatches: number;
	details: Mismatch[];
	skipped: { workload: string; impl: string; key: ImplKey; reason: string }[];
	failures: string[];
}

type Outcome = { ok: Uint8Array } | { err: string };

async function outcomeOf(impl: Impl<unknown>, input: unknown): Promise<Outcome> {
	try {
		const out = await impl.run(input);
		return { ok: impl.canon(out) };
	} catch (e) {
		return { err: e instanceof Error ? `${e.name}: ${e.message}` : String(e) };
	}
}

function groupOutcomes(impls: Impl<unknown>[], outcomes: Outcome[]): OutcomeGroup[] {
	const byKey = new Map<string, OutcomeGroup>();
	outcomes.forEach((o, i) => {
		const key = "ok" in o ? `ok:${toHex(o.ok)}` : "threw";
		const shown = "ok" in o ? toHex(o.ok) : `threw: ${o.err}`;
		const g = byKey.get(key) ?? { impls: [], output: shown };
		g.impls.push(impls[i].name);
		byKey.set(key, g);
	});
	return [...byKey.values()].sort((a, b) => b.impls.length - a.impls.length);
}

/** Culprits: every impl outside the unique largest group; on a tie, every impl. */
export function culpritsOf(groups: OutcomeGroup[]): string[] {
	const top = groups[0].impls.length;
	const tied = groups.filter((g) => g.impls.length === top).length > 1;
	return groups.slice(tied ? 0 : 1).flatMap((g) => g.impls);
}

export function previewInput(input: unknown): string {
	const s = JSON.stringify(input, (_k, v) =>
		v instanceof Uint8Array ? toHex(v) : typeof v === "bigint" ? `${v}n` : v,
	);
	return s === undefined ? String(input) : s.length > 240 ? `${s.slice(0, 240)}…` : s;
}

async function checkWorkload(w: AnyWorkload, report: ParityReport): Promise<void> {
	const impls = w.impls.filter(isAvailable);
	for (const s of w.impls) {
		if (!isAvailable(s)) report.skipped.push({ workload: w.id, impl: s.name, key: s.key, reason: s.unavailable });
	}
	if (impls.length < 2) {
		report.failures.push(`${w.id}: only ${impls.length} implementation(s) available; parity unprovable`);
		return;
	}
	for (let i = 0; i < w.corpus.length; i++) {
		const outcomes: Outcome[] = [];
		for (const impl of impls) outcomes.push(await outcomeOf(impl, w.corpus[i]));
		const groups = groupOutcomes(impls, outcomes);
		report.vectorsCompared++;
		report.outputsCompared += impls.length;
		if (groups.length > 1) {
			report.mismatches++;
			report.details.push({ workload: w.id, index: i, input: previewInput(w.corpus[i]), groups, culprits: culpritsOf(groups) });
		}
	}
}

export async function runParity(workloads: AnyWorkload[], require: readonly string[] = []): Promise<ParityReport> {
	const report: ParityReport = {
		workloads: workloads.length,
		implementations: 0,
		vectorsCompared: 0,
		outputsCompared: 0,
		mismatches: 0,
		details: [],
		skipped: [],
		failures: [],
	};
	const seen = new Set<string>();
	for (const w of workloads) {
		for (const s of w.impls) if (isAvailable(s)) seen.add(s.name);
		await checkWorkload(w, report);
	}
	report.implementations = seen.size;
	for (const key of require) {
		const slots = workloads.flatMap((w) => w.impls.filter((s) => s.key === key || s.name === key));
		if (slots.length === 0) report.failures.push(`--require=${key}: no workload has an implementation with that key`);
		for (const s of slots) {
			if (!isAvailable(s)) report.failures.push(`--require=${key}: ${s.name} unavailable (${s.unavailable})`);
		}
	}
	return report;
}

export function parityPassed(r: ParityReport): boolean {
	return r.mismatches === 0 && r.failures.length === 0;
}

function firstDiff(a: string, b: string): number {
	let i = 2;
	while (i < a.length && i < b.length && a[i] === b[i]) i++;
	return Math.floor((i - 2) / 2);
}

/** Human-readable diff: workload, input index, impl groups with hex, first differing byte offset. */
export function formatMismatches(r: ParityReport, maxPerWorkload = 5): string {
	const lines: string[] = [];
	const shown = new Map<string, number>();
	for (const m of r.details) {
		const n = shown.get(m.workload) ?? 0;
		shown.set(m.workload, n + 1);
		if (n >= maxPerWorkload) continue;
		lines.push(`MISMATCH workload=${m.workload} input#${m.index} culprit(s)=${m.culprits.join(", ")}`);
		lines.push(`  input: ${m.input}`);
		const ref = m.groups[0].output;
		for (const g of m.groups) {
			const at = g.output !== ref && g.output.startsWith("0x") && ref.startsWith("0x") ? ` (first diff @ byte ${firstDiff(ref, g.output)})` : "";
			lines.push(`  [${g.impls.join(" | ")}]${at}`);
			lines.push(`    ${g.output.length > 400 ? `${g.output.slice(0, 400)}…` : g.output}`);
		}
	}
	for (const [w, n] of shown) if (n > maxPerWorkload) lines.push(`  … ${w}: ${n - maxPerWorkload} more mismatching input(s)`);
	for (const f of r.failures) lines.push(`PARITY FAILURE ${f}`);
	return lines.join("\n");
}
