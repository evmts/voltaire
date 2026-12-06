import { hash as blake2Ts } from "../../../packages/voltaire-ts/src/crypto/Blake2/hash.js";
import { hash as keccakTs } from "../../../packages/voltaire-ts/src/crypto/Keccak256/hash.js";
import { hash as ripemdTs } from "../../../packages/voltaire-ts/src/crypto/Ripemd160/hash.js";
import { hash as sha256Ts } from "../../../packages/voltaire-ts/src/crypto/SHA256/hash.js";
import { bytes } from "../canon.ts";
import { byteCorpus, seededBytes } from "../corpus.ts";
import type { Env } from "../env.ts";
import { type AnyWorkload, defineWorkload, type ImplSlot } from "../types.ts";
import { must, slot, slots } from "./helpers.ts";

type B = Uint8Array;

function keccakImpls(env: Env): ImplSlot<B>[] {
	return slots<B>(
		slot(env, "ts", () => ({ run: (x: B) => keccakTs(x), canon: bytes })),
		slot(env, "wasm-micro", () =>
			env.microKeccak256
				? { name: "Voltaire (WASM keccak256.wasm)", run: env.microKeccak256, canon: bytes, note: "standalone micro-WASM" }
				: "wasm/crypto/keccak256.wasm not found",
		),
		slot(env, "wasm", () => ({ run: (x: B) => must(env.wasm, "wasm").keccak256(x), canon: bytes, note: "ReleaseSmall" })),
		slot(env, "native", () => ({ run: (x: B) => must(env.native, "native").Keccak256.hash(x), canon: bytes })),
		slot(env, "viem", () => ({ run: (x: B) => env.viem.keccak256(x, "bytes"), canon: bytes })),
		slot(env, "ox", () => ({ run: (x: B) => env.ox.Hash.keccak256(x, { as: "Bytes" }), canon: bytes })),
		slot(env, "ethers", () => ({ run: (x: B) => env.ethers.keccak256(x), canon: bytes, note: "returns hex string" })),
	);
}

/** Every length 0..200 (covers the 136-byte rate boundary ±1) plus multi-block sizes. */
function varlenCorpus(seed: number): B[] {
	const out: B[] = [];
	for (let len = 0; len <= 200; len++) out.push(seededBytes(len, seed + len));
	for (const len of [255, 256, 271, 272, 273, 1000, 1024, 4096, 65_000]) out.push(seededBytes(len, seed + len));
	return out;
}

export function hashingWorkloads(env: Env): AnyWorkload[] {
	const k32 = byteCorpus(32, 94, 0x1111);
	const k1k = byteCorpus(1024, 62, 0x2222);
	const batch1000 = Array.from({ length: 1000 }, (_, i) => seededBytes(32, 0x3000 + i));
	const shaCorpus = [...varlenCorpus(0x4000), ...byteCorpus(1024, 8, 0x4100)];
	return [
		defineWorkload<B>({
			id: "keccak256-32b", title: "Keccak-256 (32 B)", category: "Hashing", unit: "hash/s",
			description: "Single 32-byte Keccak-256 digest (e.g. storage slot / Merkle node).",
			corpus: k32, bench: [[seededBytes(32, 0x1111)]], impls: keccakImpls(env),
		}),
		defineWorkload<B>({
			id: "keccak256-1kb", title: "Keccak-256 (1 KB)", category: "Hashing", unit: "hash/s",
			description: "Single 1,024-byte payload Keccak-256 digest (e.g. contract initcode / RLP tx).",
			corpus: k1k, bench: [[seededBytes(1024, 0x2222)]], impls: keccakImpls(env),
		}),
		defineWorkload<B>({
			id: "keccak256-batch-1000", title: "Keccak-256 Batch (1,000 × 32 B)", category: "Hashing", unit: "batch/s",
			description: "1,000 consecutive 32-byte Keccak-256 hashes (1 batch = 1,000 hashes).",
			corpus: k32, bench: [batch1000], impls: keccakImpls(env),
		}),
		defineWorkload<B>({
			id: "keccak256-varlen", title: "Keccak-256 (0–200 B, every length)", category: "Hashing", unit: "batch/s",
			description: "Keccak-256 over every input length 0..200 B (sponge rate boundary 136 B ±1) plus multi-block sizes up to 65,000 B in the parity corpus.",
			corpus: varlenCorpus(0x2800), bench: [varlenCorpus(0x2800).slice(0, 201)], impls: keccakImpls(env),
		}),
		sha256Workload(env, shaCorpus),
		blake2Workload(env, shaCorpus),
		ripemdWorkload(env, shaCorpus),
	];
}

function sha256Workload(env: Env, corpus: B[]): AnyWorkload {
	return defineWorkload<B>({
		id: "sha256-1kb", title: "SHA-256 (1 KB)", category: "Hashing", unit: "hash/s",
		description: "Single 1,024-byte SHA-256 digest (EVM precompile 0x02 / KZG versioned hash). Parity corpus covers every length 0..200 B (55/56/64-byte padding boundaries).",
		corpus, bench: [[seededBytes(1024, 0x2222)]],
		impls: slots<B>(
			slot(env, "ts", () => ({ run: (x: B) => sha256Ts(x), canon: bytes })),
			slot(env, "wasm", () => ({ run: (x: B) => must(env.wasm, "wasm").sha256(x), canon: bytes, note: "ReleaseSmall" })),
			slot(env, "native", () => ({ run: (x: B) => must(env.native, "native").SHA256.hash(x), canon: bytes })),
			slot(env, "viem", () => ({ run: (x: B) => env.viem.sha256(x, "bytes"), canon: bytes })),
			slot(env, "ox", () => ({ run: (x: B) => env.ox.Hash.sha256(x, { as: "Bytes" }), canon: bytes })),
			slot(env, "ethers", () => ({ run: (x: B) => env.ethers.sha256(x), canon: bytes, note: "returns hex string" })),
		),
	});
}

function blake2Workload(env: Env, corpus: B[]): AnyWorkload {
	return defineWorkload<B>({
		id: "blake2b-1kb", title: "BLAKE2b-512 (1 KB)", category: "Hashing", unit: "hash/s",
		description: "Single 1,024-byte BLAKE2b-512 digest (EIP-152 / Zcash / Polkadot). viem, ox, and ethers do not ship BLAKE2b.",
		corpus, bench: [[seededBytes(1024, 0x2222)]],
		impls: slots<B>(
			slot(env, "ts", () => ({ run: (x: B) => blake2Ts(x, 64), canon: bytes })),
			slot(env, "wasm-micro", () =>
				env.microBlake2b
					? { name: "Voltaire (WASM blake2.wasm)", run: env.microBlake2b, canon: bytes, note: "standalone micro-WASM" }
					: "wasm/crypto/blake2.wasm not found",
			),
			slot(env, "wasm", () => ({ run: (x: B) => must(env.wasm, "wasm").blake2b(x), canon: bytes, note: "ReleaseSmall" })),
			slot(env, "native", () => ({ run: (x: B) => must(env.native, "native").Blake2.hash(x, 64), canon: bytes })),
		),
	});
}

function ripemdWorkload(env: Env, corpus: B[]): AnyWorkload {
	return defineWorkload<B>({
		id: "ripemd160-1kb", title: "RIPEMD-160 (1 KB)", category: "Hashing", unit: "hash/s",
		description: "Single 1,024-byte RIPEMD-160 digest (EVM precompile 0x03).",
		corpus, bench: [[seededBytes(1024, 0x2222)]],
		impls: slots<B>(
			slot(env, "ts", () => ({ run: (x: B) => ripemdTs(x), canon: bytes })),
			slot(env, "wasm", () => ({ run: (x: B) => must(env.wasm, "wasm").ripemd160(x), canon: bytes, note: "ReleaseSmall" })),
			slot(env, "native", () => ({ run: (x: B) => must(env.native, "native").Ripemd160.hash(x), canon: bytes })),
			slot(env, "viem", () => ({ run: (x: B) => env.viem.ripemd160(x, "bytes"), canon: bytes })),
			slot(env, "ox", () => ({ run: (x: B) => env.ox.Hash.ripemd160(x, { as: "Bytes" }), canon: bytes })),
			slot(env, "ethers", () => ({ run: (x: B) => env.ethers.ripemd160(x), canon: bytes, note: "returns hex string" })),
		),
	});
}
