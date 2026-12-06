import { hash as keccakTs } from "../../../packages/voltaire-ts/src/crypto/Keccak256/hash.js";
import * as AbiNs from "../../../packages/voltaire-ts/src/primitives/Abi/index.ts";
import { fromHex as addrFromHex } from "../../../packages/voltaire-ts/src/primitives/Address/fromHex.js";
import { ToChecksummed } from "../../../packages/voltaire-ts/src/primitives/Address/toChecksummed.js";
import { bytes, concat, u256 } from "../canon.ts";
import { bigFromBytes, seededBytes } from "../corpus.ts";
import type { Env } from "../env.ts";
import { type AnyWorkload, defineWorkload } from "../types.ts";
import { hex, must, slot, slots } from "./helpers.ts";

type Addr = `0x${string}`;
const toChecksummedTs = ToChecksummed({ keccak256: keccakTs });

export const ERC20_ABI = [
	{
		type: "function", name: "transfer", stateMutability: "nonpayable",
		inputs: [{ name: "to", type: "address" }, { name: "amount", type: "uint256" }],
		outputs: [{ name: "", type: "bool" }],
	},
	{
		type: "event", name: "Transfer", anonymous: false,
		inputs: [
			{ indexed: true, name: "from", type: "address" },
			{ indexed: true, name: "to", type: "address" },
			{ indexed: false, name: "value", type: "uint256" },
		],
	},
] as const;

export interface Call {
	to: Addr;
	amount: bigint;
}

const MAX = (1n << 256n) - 1n;

export function transferCall(i: number): Call {
	return { to: toChecksummedTs(addrFromHex(hex(seededBytes(20, 0x70000 + i)))) as Addr, amount: BigInt(i + 1) * 1_000_000_000_000_000n };
}

function transferCorpus(): Call[] {
	const zero = toChecksummedTs(addrFromHex(`0x${"00".repeat(20)}`)) as Addr;
	const ff = toChecksummedTs(addrFromHex(`0x${"ff".repeat(20)}`)) as Addr;
	const edge: Call[] = [
		{ to: zero, amount: 0n }, { to: ff, amount: MAX }, { to: ff, amount: 1n },
		{ to: zero, amount: 1n << 255n }, { to: ff, amount: (1n << 128n) - 1n },
	];
	const seeded = Array.from({ length: 123 }, (_, i) => ({ ...transferCall(i), amount: bigFromBytes(seededBytes(32, 0x71000 + i)) }));
	return [...edge, ...seeded];
}

/** Output: calldata ‖ decoded `to` (20 address bytes; decoders return bytes or checksummed hex) ‖ decoded amount (u256). */
const abiCanon = (o: unknown) => {
	const { enc, args } = o as { enc: unknown; args: readonly unknown[] };
	return concat(bytes(enc), bytes(args[0]), u256(args[1]));
};

export function abiTransferWorkload(env: Env): AnyWorkload {
	const vAbi = AbiNs.Abi(ERC20_ABI);
	const ethersIface = env.ethers ? new env.ethers.Interface(ERC20_ABI) : null;
	const oxFn = env.ox ? env.ox.AbiFunction.fromAbi(ERC20_ABI, "transfer") : null;
	return defineWorkload<Call>({
		id: "abi-erc20-transfer-batch-1000", title: "ABI ERC-20 transfer Encode + Decode (Batch 1,000)", category: "Encoding", unit: "batch/s",
		description: "Encode and decode 1,000 ERC-20 `transfer(address,uint256)` calldata payloads. Output compared as calldata ‖ decoded address bytes ‖ decoded uint256.",
		corpus: transferCorpus(), bench: [Array.from({ length: 1000 }, (_, i) => transferCall(i))],
		impls: slots<Call>(
			slot(env, "ts", () => ({
				run: (c: Call) => {
					const enc = vAbi.encode("transfer", [c.to, c.amount] as never);
					return { enc, args: (vAbi.decodeData(enc) as { args: readonly unknown[] }).args };
				},
				canon: abiCanon,
			})),
			slot(env, "wasm", () => ({
				// The C ABI takes/returns values as strings (uint256 in decimal); BigInt() is representation only.
				run: (c: Call) => {
					const w = must(env.wasm, "wasm");
					const types = ["address", "uint256"];
					const enc = w.abiEncodeFunctionData("transfer(address,uint256)", types, [c.to, c.amount.toString()]);
					const p = w.abiDecodeFunctionData(enc, types).parameters;
					return { enc, args: [p[0], BigInt(p[1])] };
				},
				canon: abiCanon,
				note: "ReleaseSmall, JSON string values",
			})),
			slot(env, "viem", () => ({
				run: (c: Call) => {
					const enc = env.viem.encodeFunctionData({ abi: ERC20_ABI, functionName: "transfer", args: [c.to, c.amount] });
					return { enc, args: env.viem.decodeFunctionData({ abi: ERC20_ABI, data: enc }).args };
				},
				canon: abiCanon,
			})),
			slot(env, "ox", () => ({
				run: (c: Call) => {
					const enc = env.ox.AbiFunction.encodeData(oxFn, [c.to, c.amount]);
					return { enc, args: env.ox.AbiFunction.decodeData(oxFn, enc) };
				},
				canon: abiCanon,
			})),
			slot(env, "ethers", () => ({
				run: (c: Call) => {
					const enc = must(ethersIface, "ethers").encodeFunctionData("transfer", [c.to, c.amount]);
					return { enc, args: [...must(ethersIface, "ethers").decodeFunctionData("transfer", enc)] };
				},
				canon: abiCanon,
			})),
		),
	});
}

export interface LogInput {
	topicsHex: [Addr, Addr, Addr];
	topicsBytes: Uint8Array[];
	dataHex: Addr;
	dataBytes: Uint8Array;
}

function makeLog(from: Uint8Array, to: Uint8Array, value: bigint): LogInput {
	const t0 = keccakTs(new TextEncoder().encode("Transfer(address,address,uint256)"));
	const pad = (a: Uint8Array) => Uint8Array.of(...new Uint8Array(12), ...a);
	const topicsBytes = [t0, pad(from), pad(to)];
	const dataBytes = u256(value);
	return { topicsHex: topicsBytes.map(hex) as [Addr, Addr, Addr], topicsBytes, dataBytes, dataHex: hex(dataBytes) };
}

export function abiLogWorkload(env: Env): AnyWorkload {
	const evt = ERC20_ABI[1];
	const edge = [makeLog(new Uint8Array(20), new Uint8Array(20).fill(0xff), 0n), makeLog(new Uint8Array(20).fill(0xff), new Uint8Array(20), MAX)];
	const seeded = Array.from({ length: 126 }, (_, i) => makeLog(seededBytes(20, 0x80000 + i), seededBytes(20, 0x81000 + i), bigFromBytes(seededBytes(32, 0x82000 + i))));
	const bench = Array.from({ length: 1000 }, (_, i) => makeLog(seededBytes(20, 0x80000 + i), seededBytes(20, 0x70000 + i), BigInt(i + 1) * 10n ** 15n));
	const ethersIface = env.ethers ? new env.ethers.Interface(ERC20_ABI) : null;
	const oxEvt = env.ox ? env.ox.AbiEvent.fromAbi(ERC20_ABI, "Transfer") : null;
	type Args = { from: unknown; to: unknown; value: unknown };
	const c = (o: unknown) => concat(bytes((o as Args).from), bytes((o as Args).to), u256((o as Args).value));
	return defineWorkload<LogInput>({
		id: "abi-erc20-log-decode-batch-1000", title: "ABI ERC-20 Transfer Log Decode (Batch 1,000)", category: "Encoding", unit: "batch/s",
		description: "Decode 1,000 indexed ERC-20 `Transfer(indexed from, indexed to, value)` event logs. Output compared as from ‖ to (address bytes) ‖ value (u256).",
		corpus: [...edge, ...seeded], bench: [bench],
		impls: slots<LogInput>(
			slot(env, "ts", () => ({ run: (l: LogInput) => AbiNs.Event.decodeLog(evt as never, l.dataBytes, l.topicsBytes as never), canon: c })),
			slot(env, "viem", () => ({ run: (l: LogInput) => env.viem.decodeEventLog({ abi: ERC20_ABI, data: l.dataHex, topics: l.topicsHex }).args, canon: c })),
			slot(env, "ox", () => ({ run: (l: LogInput) => env.ox.AbiEvent.decode(oxEvt, { data: l.dataHex, topics: l.topicsHex }), canon: c })),
			slot(env, "ethers", () => ({ run: (l: LogInput) => must(ethersIface, "ethers").parseLog({ data: l.dataHex, topics: l.topicsHex }).args, canon: c })),
		),
	});
}
