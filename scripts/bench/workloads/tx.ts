import { hash as txHash } from "../../../packages/voltaire-ts/src/primitives/Transaction/EIP1559/hash.js";
import { serialize as txSerialize } from "../../../packages/voltaire-ts/src/primitives/Transaction/EIP1559/serialize.js";
import { bytes, concat } from "../canon.ts";
import { bigFromBytes, seededBytes, seededInt } from "../corpus.ts";
import type { Env } from "../env.ts";
import { type AnyWorkload, defineWorkload } from "../types.ts";
import { hex, slot, slots } from "./helpers.ts";
import { sigFixtures } from "./secp256k1.ts";

type Hex = `0x${string}`;

export interface TxInput {
	chainId: bigint;
	nonce: bigint;
	maxPriorityFeePerGas: bigint;
	maxFeePerGas: bigint;
	gasLimit: bigint;
	to: Uint8Array | null;
	value: bigint;
	data: Uint8Array;
	accessList: { address: Uint8Array; storageKeys: Uint8Array[] }[];
	yParity: number;
	r: Uint8Array;
	s: Uint8Array;
}

const CHAIN_IDS = [1n, 10n, 137n, 8453n, 11155111n, (1n << 32n) - 1n];

/** Seeded signed EIP-1559 txs; signature scalars come from real low-s signatures (first tx forces a leading-zero r). */
export function txCorpus(n: number, seed: number): TxInput[] {
	const sigs = sigFixtures();
	return Array.from({ length: n }, (_, i) => {
		const sig = sigs[i % sigs.length];
		const r = Uint8Array.from(sig.r);
		if (i === 0) r[0] = 0;
		const keys = seededInt(4, seed + i);
		return {
			chainId: CHAIN_IDS[i % CHAIN_IDS.length],
			nonce: i === 1 ? 0n : BigInt(seededInt(2 ** 31, seed + 7 * i)),
			maxPriorityFeePerGas: i === 2 ? 0n : 1_500_000_000n + BigInt(i),
			maxFeePerGas: 50_000_000_000n + BigInt(i) * 1_000_003n,
			gasLimit: 21_000n + BigInt(seededInt(1_000_000, seed + 3 * i)),
			to: i % 9 === 4 ? null : seededBytes(20, seed + 11 * i),
			value: i === 3 ? (1n << 256n) - 1n : i % 5 === 0 ? 0n : bigFromBytes(seededBytes(12, seed + 13 * i)),
			data: seededBytes(i % 7 === 0 ? 0 : (i * 31) % 300, seed + 17 * i),
			accessList: i % 3 === 0 ? [] : [{ address: seededBytes(20, seed + 19 * i), storageKeys: Array.from({ length: keys }, (_, k) => seededBytes(32, seed + 23 * i + k)) }],
			yParity: sig.yParity, r, s: sig.s,
		};
	});
}

const hexAccessList = (t: TxInput) => t.accessList.map((a) => ({ address: hex(a.address), storageKeys: a.storageKeys.map(hex) }));

/** Output: signed serialization ‖ transaction hash. */
const txCanon = (o: unknown) => concat(bytes((o as { raw: unknown }).raw), bytes((o as { hash: unknown }).hash));

function viemTx(env: Env, t: TxInput) {
	const raw = env.viem.serializeTransaction(
		{ type: "eip1559", chainId: Number(t.chainId), nonce: Number(t.nonce), maxPriorityFeePerGas: t.maxPriorityFeePerGas, maxFeePerGas: t.maxFeePerGas, gas: t.gasLimit, to: t.to ? hex(t.to) : undefined, value: t.value, data: hex(t.data), accessList: hexAccessList(t) },
		{ r: hex(t.r), s: hex(t.s), yParity: t.yParity },
	);
	return { raw, hash: env.viem.keccak256(raw) };
}

function oxTx(env: Env, t: TxInput) {
	const env1559 = env.ox.TxEnvelopeEip1559.from({
		chainId: Number(t.chainId), nonce: t.nonce, maxPriorityFeePerGas: t.maxPriorityFeePerGas, maxFeePerGas: t.maxFeePerGas, gas: t.gasLimit,
		to: t.to ? hex(t.to) : undefined, value: t.value, data: hex(t.data), accessList: hexAccessList(t),
		r: hex(t.r), s: hex(t.s), yParity: t.yParity,
	});
	return { raw: env.ox.TxEnvelopeEip1559.serialize(env1559), hash: env.ox.TxEnvelopeEip1559.hash(env1559) };
}

function ethersTx(env: Env, t: TxInput) {
	const tx = env.ethers.Transaction.from({
		type: 2, chainId: t.chainId, nonce: Number(t.nonce), maxPriorityFeePerGas: t.maxPriorityFeePerGas, maxFeePerGas: t.maxFeePerGas,
		gasLimit: t.gasLimit, to: t.to ? hex(t.to) : null, value: t.value, data: hex(t.data), accessList: hexAccessList(t),
		signature: { r: hex(t.r), s: hex(t.s), yParity: t.yParity },
	});
	return { raw: tx.serialized as Hex, hash: tx.hash as Hex };
}

export function txEip1559Workload(env: Env): AnyWorkload {
	const tsTx = (t: TxInput) => ({ type: 2, ...t });
	return defineWorkload<TxInput>({
		id: "tx-eip1559-serialize-hash-batch-100", title: "EIP-1559 Transaction Serialize + Hash (Batch 100)", category: "Transactions", unit: "batch/s",
		description: "Serialize 100 signed EIP-1559 transactions (contract creation, empty/large calldata, access lists, uint256-max value, leading-zero r) and compute the transaction hash. Output compared as signed RLP envelope ‖ hash.",
		corpus: txCorpus(96, 0x120000), bench: [txCorpus(100, 0x130000)],
		impls: slots<TxInput>(
			slot(env, "ts", () => ({ run: (t: TxInput) => ({ raw: txSerialize(tsTx(t) as never), hash: txHash(tsTx(t) as never) }), canon: txCanon })),
			slot(env, "viem", () => ({ run: (t: TxInput) => viemTx(env, t), canon: txCanon })),
			slot(env, "ox", () => ({ run: (t: TxInput) => oxTx(env, t), canon: txCanon })),
			slot(env, "ethers", () => ({ run: (t: TxInput) => ethersTx(env, t), canon: txCanon })),
		),
	});
}
