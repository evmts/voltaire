/**
 * Shared types for the cross-implementation benchmark suite.
 *
 * A workload is a pure function family: every implementation maps the same
 * input to an output, and `canon` turns that output into bytes. The parity
 * gate compares those bytes across implementations with zero tolerance before
 * any timing is reported.
 */

/** Stable implementation keys accepted by `--require=`. */
export type ImplKey = "ts" | "wasm" | "wasm-micro" | "native" | "viem" | "ox" | "ethers";

export const IMPL_LABELS: Record<ImplKey, string> = {
	ts: "Voltaire (Pure TS)",
	wasm: "Voltaire (WASM primitives.wasm)",
	"wasm-micro": "Voltaire (WASM micro)",
	native: "Voltaire (Native Zig FFI)",
	viem: "viem",
	ox: "ox",
	ethers: "ethers",
};

export interface Impl<I> {
	key: ImplKey;
	/** Display name (defaults to IMPL_LABELS[key]). */
	name: string;
	/** Compute the workload output for one input. May be async (viem sign/recover). */
	run: (input: I) => unknown;
	/** Canonical byte form of `run`'s output. Must be total for every output `run` can return. */
	canon: (output: unknown) => Uint8Array;
	/** Hook executed before each timed sample (e.g. clear ox caches). Never during parity. */
	beforeSample?: () => void;
	note?: string;
}

export interface UnavailableImpl {
	key: ImplKey;
	name: string;
	unavailable: string;
}

export type ImplSlot<I> = Impl<I> | UnavailableImpl;

export interface Workload<I> {
	id: string;
	title: string;
	category: string;
	unit: string;
	description: string;
	/** Deterministic parity corpus (edge cases + seeded pseudo-random). */
	corpus: readonly I[];
	/** Timed batches; one timed op = run every input of one batch (batches rotate per op). */
	bench: readonly (readonly I[])[];
	impls: ImplSlot<I>[];
}

/** Type-erased workload. Inputs only ever flow from a workload's own corpus into its own impls. */
export type AnyWorkload = Workload<unknown>;

export function defineWorkload<I>(w: Workload<I>): AnyWorkload {
	return w as unknown as AnyWorkload;
}

export function isAvailable<I>(slot: ImplSlot<I>): slot is Impl<I> {
	return !("unavailable" in slot);
}

export interface Stats {
	samples: number;
	minNs: number;
	maxNs: number;
	meanNs: number;
	medianNs: number;
	p95Ns: number;
	p99Ns: number;
	q1Ns: number;
	q3Ns: number;
	iqrNs: number;
	madNs: number;
	stddevNs: number;
}

export interface TimingEntry {
	impl: string;
	key: ImplKey;
	opsPerSec: number;
	/** Inner iterations per sample; stats are per single op. */
	innerIterations: number;
	warm: Stats;
	/** Cold first-op wall time in a fresh process (null when `--no-cold`). */
	cold: Stats | null;
	note?: string;
}

export interface WorkloadReport {
	id: string;
	title: string;
	category: string;
	unit: string;
	batchSize: number;
	description: string;
	corpusSize: number;
	results: TimingEntry[];
	skipped: { impl: string; key: ImplKey; reason: string }[];
}
