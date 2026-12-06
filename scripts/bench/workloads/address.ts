import { hash as keccakTs } from "../../../packages/voltaire-ts/src/crypto/Keccak256/hash.js";
import { derivePublicKey } from "../../../packages/voltaire-ts/src/crypto/Secp256k1/derivePublicKey.js";
import { fromHex } from "../../../packages/voltaire-ts/src/primitives/Address/fromHex.js";
import { FromPublicKey } from "../../../packages/voltaire-ts/src/primitives/Address/fromPublicKey.js";
import { ToChecksummed } from "../../../packages/voltaire-ts/src/primitives/Address/toChecksummed.js";
import { bytes, utf8 } from "../canon.ts";
import { EDGE_PRIVATE_KEYS, seededBytes, seededPrivateKey } from "../corpus.ts";
import type { Env } from "../env.ts";
import { type AnyWorkload, defineWorkload } from "../types.ts";
import { hex, must, slot, slots } from "./helpers.ts";

type Addr = `0x${string}`;
const toChecksummedTs = ToChecksummed({ keccak256: keccakTs });
const fromPublicKeyTs = FromPublicKey({ keccak256: keccakTs });

/**
 * Lowercase inputs (edge patterns + seeded) followed by already-checksummed
 * copies of the first 16 seeded ones. All-uppercase input is excluded: viem
 * rejects it (strict EIP-55) while ethers accepts it, a documented API choice.
 */
function checksumCorpus(): Addr[] {
	const edge: Addr[] = [
		`0x${"00".repeat(20)}`,
		`0x${"ff".repeat(20)}`,
		`0x${"1234567890".repeat(4)}`,
		`0x${"abcdef".repeat(6)}abcd`,
		`0x${"0a".repeat(20)}`,
	];
	const seeded = Array.from({ length: 256 }, (_, i) => hex(seededBytes(20, 0x900000 + i)));
	const mixed = seeded.slice(0, 16).map((a) => toChecksummedTs(fromHex(a)) as Addr);
	return [...edge, ...seeded, ...mixed];
}

export function addressChecksumWorkload(env: Env): AnyWorkload {
	// 25 × 1,000 unique addresses (> 3× viem's 8,192-entry LRU) rotated per op.
	const pool = Array.from({ length: 25 }, (_, b) =>
		Array.from({ length: 1000 }, (_, i) => hex(seededBytes(20, 0x900000 + b * 1000 + i))),
	);
	return defineWorkload<Addr>({
		id: "address-checksum-batch-1000", title: "Address Parse + EIP-55 Checksum (Batch 1,000)",
		category: "Primitives", unit: "batch/s",
		description: "Parse 1,000 unique hex addresses and compute EIP-55 checksums (rotated across 25,000 unique addresses to prevent LRU cache distortion). Output compared as the exact checksummed string.",
		corpus: checksumCorpus(), bench: pool,
		impls: slots<Addr>(
			slot(env, "ts", () => ({ run: (a: Addr) => toChecksummedTs(fromHex(a)), canon: utf8 })),
			slot(env, "wasm", () => ({
				run: (a: Addr) => must(env.wasm, "wasm").addressToChecksumHex(must(env.wasm, "wasm").addressFromHex(a)),
				canon: utf8, note: "ReleaseSmall",
			})),
			slot(env, "native", () => {
				const f = ToChecksummed({ keccak256: must(env.native, "native").Keccak256.hash });
				return { run: (a: Addr) => f(fromHex(a)), canon: utf8, note: "Native Keccak-256" };
			}),
			slot(env, "viem", () => ({ run: (a: Addr) => env.viem.getAddress(a), canon: utf8, note: "cold pool (>8192 LRU)" })),
			slot(env, "ox", () => ({
				run: (a: Addr) => env.ox.Address.checksum(a), canon: utf8,
				beforeSample: () => env.ox.Caches.clear(), note: "cold (Caches.clear per sample)",
			})),
			slot(env, "ethers", () => ({ run: (a: Addr) => env.ethers.getAddress(a), canon: utf8 })),
		),
	});
}

interface PubInput {
	pub64: Uint8Array;
	pubHex: Addr;
}

/**
 * Output canonicalized to the 20 address bytes: libraries return bytes,
 * lowercase hex, or checksummed hex by design; checksum casing is gated by
 * address-checksum-batch-1000.
 */
export function addressFromPublicKeyWorkload(env: Env): AnyWorkload {
	const privs = [...EDGE_PRIVATE_KEYS, ...Array.from({ length: 91 }, (_, i) => seededPrivateKey(0xc0000 + i))];
	const corpus: PubInput[] = privs.map((p) => {
		const pub64 = derivePublicKey(p as never) as Uint8Array;
		return { pub64, pubHex: hex(Uint8Array.of(4, ...pub64)) };
	});
	return defineWorkload<PubInput>({
		id: "address-from-public-key", title: "Address from secp256k1 Public Key", category: "Primitives", unit: "batch/s",
		description: "Derive the 20-byte address keccak256(x ‖ y)[12:] for 96 public keys (1 batch = 96 derivations).",
		corpus, bench: [corpus],
		impls: slots<PubInput>(
			slot(env, "ts", () => ({ run: (x: PubInput) => fromPublicKeyTs(x.pub64), canon: bytes })),
			slot(env, "viem", () => ({ run: (x: PubInput) => env.viemAccounts.publicKeyToAddress(x.pubHex), canon: bytes })),
			slot(env, "ox", () => ({ run: (x: PubInput) => env.ox.Address.fromPublicKey(env.ox.PublicKey.from(x.pubHex)), canon: bytes })),
			slot(env, "ethers", () => ({ run: (x: PubInput) => env.ethers.computeAddress(x.pubHex), canon: bytes })),
		),
	});
}
