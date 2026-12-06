import { hashTypedData } from "../../../packages/voltaire-ts/src/crypto/EIP712/EIP712.js";
import { bytes } from "../canon.ts";
import { bigFromBytes, seededBytes, seededInt } from "../corpus.ts";
import type { Env } from "../env.ts";
import { type AnyWorkload, defineWorkload } from "../types.ts";
import { hex, slot, slots } from "./helpers.ts";

/**
 * Nested structs, struct arrays, dynamic string/bytes, bytes32, bool, uint256,
 * uint256[] and NEGATIVE narrow signed integers (int8, int64): EIP-712 encodes
 * every atomic value as its 32-byte ABI encoding, so intN is sign-extended.
 */
const TYPES = {
	Person: [
		{ name: "name", type: "string" },
		{ name: "wallet", type: "address" },
	],
	Mail: [
		{ name: "from", type: "Person" },
		{ name: "to", type: "Person[]" },
		{ name: "contents", type: "string" },
		{ name: "amount", type: "uint256" },
		{ name: "delta", type: "int64" },
		{ name: "tiny", type: "int8" },
		{ name: "flag", type: "bool" },
		{ name: "tag", type: "bytes32" },
		{ name: "blob", type: "bytes" },
		{ name: "ids", type: "uint256[]" },
	],
} as const;

interface Person<A> {
	name: string;
	wallet: A;
}

interface Mail<A, B> {
	from: Person<A>;
	to: Person<A>[];
	contents: string;
	amount: bigint;
	delta: bigint;
	tiny: bigint;
	flag: boolean;
	tag: B;
	blob: B;
	ids: bigint[];
}

export interface TypedInput {
	/** Voltaire form: addresses / bytes as Uint8Array. */
	ts: { domain: Record<string, unknown>; message: Mail<Uint8Array, Uint8Array> };
	/** viem / ox / ethers form: addresses / bytes as 0x hex. */
	hex: { domain: Record<string, unknown>; message: Mail<string, string> };
}

const INT64_MIN = -(1n << 63n);
const TINY = [-128n, -1n, 0n, 1n, 127n, -2n, -100n];
const DELTA = [INT64_MIN, -1n, 0n, (1n << 63n) - 1n, -123_456_789n];

function person(i: number, seed: number): Person<Uint8Array> {
	return { name: i % 4 === 0 ? "" : `person-${i}-ünïcødé`, wallet: seededBytes(20, seed + i) };
}

function mail(i: number, seed: number): Mail<Uint8Array, Uint8Array> {
	return {
		from: person(i, seed),
		to: Array.from({ length: seededInt(3, seed + i) }, (_, k) => person(i * 10 + k + 1, seed + 0x100)),
		contents: "x".repeat(seededInt(200, seed + 2 * i)),
		amount: i === 0 ? (1n << 256n) - 1n : bigFromBytes(seededBytes(16, seed + 3 * i)),
		delta: i < DELTA.length ? DELTA[i] : -BigInt(seededInt(2 ** 31, seed + 5 * i)) * (i % 2 === 0 ? 1n : -1n),
		tiny: TINY[i % TINY.length],
		flag: i % 2 === 0,
		tag: seededBytes(32, seed + 7 * i),
		blob: seededBytes(seededInt(100, seed + 9 * i), seed + 11 * i),
		ids: Array.from({ length: i % 4 }, (_, k) => BigInt(k * 1000 + i)),
	};
}

function toHexMail(m: Mail<Uint8Array, Uint8Array>): Mail<string, string> {
	const p = (x: Person<Uint8Array>) => ({ name: x.name, wallet: hex(x.wallet) });
	return { ...m, from: p(m.from), to: m.to.map(p), tag: hex(m.tag), blob: hex(m.blob) };
}

function typedCorpus(n: number, seed: number): TypedInput[] {
	return Array.from({ length: n }, (_, i) => {
		const contract = seededBytes(20, seed + 0x9999 + i);
		const chainId = BigInt(1 + (i % 5) * 137);
		const m = mail(i, seed);
		return {
			ts: { domain: { name: "Ether Mail", version: `${1 + (i % 3)}`, chainId, verifyingContract: contract }, message: m },
			hex: { domain: { name: "Ether Mail", version: `${1 + (i % 3)}`, chainId, verifyingContract: hex(contract) }, message: toHexMail(m) },
		};
	});
}

export function eip712Workload(env: Env): AnyWorkload {
	return defineWorkload<TypedInput>({
		id: "eip712-hash-batch-100", title: "EIP-712 hashTypedData (Batch 100)", category: "Cryptography", unit: "batch/s",
		description: "Hash 100 EIP-712 typed messages (nested structs, struct arrays, string/bytes, bytes32, uint256[], negative int8/int64).",
		corpus: typedCorpus(96, 0x140000), bench: [typedCorpus(100, 0x150000)],
		impls: slots<TypedInput>(
			slot(env, "ts", () => ({ run: (x: TypedInput) => hashTypedData({ domain: x.ts.domain, types: TYPES, primaryType: "Mail", message: x.ts.message } as never), canon: bytes })),
			slot(env, "viem", () => ({ run: (x: TypedInput) => env.viem.hashTypedData({ domain: x.hex.domain, types: TYPES, primaryType: "Mail", message: x.hex.message }), canon: bytes })),
			slot(env, "ox", () => ({ run: (x: TypedInput) => env.ox.TypedData.getSignPayload({ domain: x.hex.domain, types: TYPES, primaryType: "Mail", message: x.hex.message }), canon: bytes })),
			slot(env, "ethers", () => ({ run: (x: TypedInput) => env.ethers.TypedDataEncoder.hash(x.hex.domain, TYPES, x.hex.message), canon: bytes })),
		),
	});
}
