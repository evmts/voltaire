import { decode as rlpDecode } from "../../../packages/voltaire-ts/src/primitives/Rlp/decode.js";
import { encode as rlpEncode } from "../../../packages/voltaire-ts/src/primitives/Rlp/encode.js";
import { fromBytes as hexFromBytes } from "../../../packages/voltaire-ts/src/primitives/Hex/fromBytes.js";
import { toBytes as hexToBytes } from "../../../packages/voltaire-ts/src/primitives/Hex/toBytes.js";
import { bytes, concat, tree, utf8 } from "../canon.ts";
import { filled, seededBytes } from "../corpus.ts";
import type { Env } from "../env.ts";
import { type AnyWorkload, defineWorkload } from "../types.ts";
import { hex, must, slot, slots } from "./helpers.ts";

type Item = Uint8Array | Item[];
type HexItem = string | HexItem[];
interface RlpInput {
	item: Item;
	hexItem: HexItem;
}

const toHexItem = (x: Item): HexItem => (x instanceof Uint8Array ? hex(x) : x.map(toHexItem));
type Branded = { type: "bytes"; value: Uint8Array } | { type: "list"; value: Branded[] };
const unbrand = (d: Branded): Item => (d.type === "list" ? d.value.map(unbrand) : d.value);

function eip1559Payload(i: number): Item {
	const nonce = i === 0 ? new Uint8Array(0) : Uint8Array.of((i >> 8) & 0xff, i & 0xff).slice(i < 256 ? 1 : 0);
	const to = seededBytes(20, 0xa0000 + i);
	return [
		Uint8Array.of(1), nonce, Uint8Array.of(0x59, 0x68, 0x2f, 0x00), Uint8Array.of(0x0b, 0xa4, 0x3b, 0x74, 0x00),
		Uint8Array.of(0x01, 0x11, 0x70), to, new Uint8Array(0), seededBytes(68, 0xa8000 + i), [[to, [seededBytes(32, 0xb0000 + i)]]],
	];
}

/** Short/long string and list length-prefix boundaries (0x80, 0xb7/0xb8, 0xc0, 0xf7/0xf8) and nesting. */
function rlpEdgeItems(): Item[] {
	return [
		new Uint8Array(0), Uint8Array.of(0), Uint8Array.of(0x7f), Uint8Array.of(0x80), Uint8Array.of(0xff),
		filled(55, 0xaa), filled(56, 0xbb), filled(255, 1), filled(256, 2), filled(65_536, 3),
		[], [[]], [[], [[]]], [[[[[]]]]], [filled(53, 4)], [filled(54, 5)], [filled(55, 6)],
		Array.from({ length: 100 }, (_, i) => Uint8Array.of(i)), [new Uint8Array(0), [Uint8Array.of(0x80)], filled(60, 7)],
	];
}

export function rlpEip1559Workload(env: Env): AnyWorkload {
	const mk = (item: Item): RlpInput => ({ item, hexItem: toHexItem(item) });
	const corpus = [...rlpEdgeItems(), ...Array.from({ length: 64 }, (_, i) => eip1559Payload(i))].map(mk);
	const bench = Array.from({ length: 1000 }, (_, i) => mk(eip1559Payload(i)));
	const c = (o: unknown) => concat(bytes((o as { enc: unknown }).enc), tree((o as { dec: unknown }).dec));
	return defineWorkload<RlpInput>({
		id: "rlp-eip1559-batch-1000", title: "RLP EIP-1559 Transaction Encode + Decode (Batch 1,000)", category: "Encoding", unit: "batch/s",
		description: "Canonical RLP encode + decode of 1,000 realistic EIP-1559 payloads (68-byte calldata + access list). Parity corpus adds every length-prefix boundary and nesting edge case; output compared as encoding ‖ codec-independent tree of the decoded value.",
		corpus, bench: [bench],
		impls: slots<RlpInput>(
			slot(env, "ts", () => ({
				run: (x: RlpInput) => {
					const enc = rlpEncode(x.item as never);
					return { enc, dec: unbrand((rlpDecode(enc) as { data: Branded }).data) };
				},
				canon: c,
			})),
			slot(env, "viem", () => ({
				run: (x: RlpInput) => {
					const enc = env.viem.toRlp(x.item, "bytes");
					return { enc, dec: env.viem.fromRlp(enc, "bytes") };
				},
				canon: c,
			})),
			slot(env, "ox", () => ({
				run: (x: RlpInput) => {
					const enc = env.ox.Rlp.from(x.item, { as: "Bytes" });
					return { enc, dec: env.ox.Rlp.to(enc, { as: "Bytes" }) };
				},
				canon: c,
			})),
			slot(env, "ethers", () => ({
				run: (x: RlpInput) => {
					const enc = env.ethers.encodeRlp(x.hexItem);
					return { enc, dec: env.ethers.decodeRlp(enc) };
				},
				canon: c, note: "hex string API",
			})),
		),
	});
}

/** Every single byte 0x00..0xff (0x80 boundary) and every length 0..80 (55/56 boundary), plus long strings. */
function byteStringCorpus(seed: number): Uint8Array[] {
	const out: Uint8Array[] = [];
	for (let b = 0; b < 256; b++) out.push(Uint8Array.of(b));
	for (let len = 0; len <= 80; len++) out.push(seededBytes(len, seed + len));
	for (const len of [255, 256, 1024, 65_535, 65_536]) out.push(seededBytes(len, seed + len));
	return out;
}

export function rlpBytesWorkload(env: Env): AnyWorkload {
	type B = Uint8Array;
	const corpus = byteStringCorpus(0xd0000);
	return defineWorkload<B>({
		id: "rlp-encode-bytes", title: "RLP Encode Byte String (0–80 B, Batch 81)", category: "Encoding", unit: "batch/s",
		description: "RLP-encode one byte string per length 0..80 B; parity corpus adds all 256 single-byte strings and 64 KiB strings.",
		corpus, bench: [corpus.slice(256, 337)],
		impls: slots<B>(
			slot(env, "ts", () => ({ run: (x: B) => rlpEncode(x), canon: bytes })),
			slot(env, "wasm", () => ({ run: (x: B) => must(env.wasm, "wasm").rlpEncodeBytes(x), canon: bytes, note: "ReleaseSmall" })),
			slot(env, "viem", () => ({ run: (x: B) => env.viem.toRlp(x, "bytes"), canon: bytes })),
			slot(env, "ox", () => ({ run: (x: B) => env.ox.Rlp.from(x, { as: "Bytes" }), canon: bytes })),
			slot(env, "ethers", () => ({ run: (x: B) => env.ethers.encodeRlp(x), canon: bytes })),
		),
	});
}

export function hexEncodeWorkload(env: Env): AnyWorkload {
	type B = Uint8Array;
	const corpus = byteStringCorpus(0xe0000);
	return defineWorkload<B>({
		id: "hex-encode-batch-1000", title: "Bytes → Hex String (Batch 1,000 × 32 B)", category: "Encoding", unit: "batch/s",
		description: "Encode 1,000 32-byte values as 0x-prefixed hex. Output compared as the exact string (lowercase digits are part of the output).",
		corpus, bench: [Array.from({ length: 1000 }, (_, i) => seededBytes(32, 0xe8000 + i))],
		impls: slots<B>(
			slot(env, "ts", () => ({ run: (x: B) => hexFromBytes(x), canon: utf8 })),
			slot(env, "wasm", () => ({ run: (x: B) => must(env.wasm, "wasm").bytesToHex(x), canon: utf8, note: "ReleaseSmall" })),
			slot(env, "viem", () => ({ run: (x: B) => env.viem.bytesToHex(x), canon: utf8 })),
			slot(env, "ox", () => ({ run: (x: B) => env.ox.Hex.fromBytes(x), canon: utf8 })),
			slot(env, "ethers", () => ({ run: (x: B) => env.ethers.hexlify(x), canon: utf8 })),
		),
	});
}

/**
 * Even-length hex in lowercase, UPPERCASE digits and mixed case. Odd-length
 * input is excluded: viem left-pads it while ethers rejects it (documented
 * API choices, not byte-level disagreement).
 */
export function hexDecodeWorkload(env: Env): AnyWorkload {
	const lower = byteStringCorpus(0xf0000).map(hex);
	const upper = lower.slice(256).map((h) => `0x${h.slice(2).toUpperCase()}`);
	const mixed = lower.slice(256).map((h) => `0x${[...h.slice(2)].map((ch, i) => (i % 3 === 0 ? ch.toUpperCase() : ch)).join("")}`);
	const bench = Array.from({ length: 1000 }, (_, i) => hex(seededBytes(32, 0xf8000 + i)) as string);
	return defineWorkload<string>({
		id: "hex-decode-batch-1000", title: "Hex String → Bytes (Batch 1,000 × 32 B)", category: "Encoding", unit: "batch/s",
		description: "Decode 1,000 0x-prefixed 32-byte hex strings to bytes; parity corpus covers lowercase, UPPERCASE and mixed-case digits.",
		corpus: [...lower, ...upper, ...mixed], bench: [bench],
		impls: slots<string>(
			slot(env, "ts", () => ({ run: (x: string) => hexToBytes(x as never), canon: bytes })),
			slot(env, "wasm", () => ({ run: (x: string) => must(env.wasm, "wasm").hexToBytes(x), canon: bytes, note: "ReleaseSmall" })),
			slot(env, "viem", () => ({ run: (x: string) => env.viem.hexToBytes(x), canon: bytes })),
			slot(env, "ox", () => ({ run: (x: string) => env.ox.Bytes.fromHex(x), canon: bytes })),
			slot(env, "ethers", () => ({ run: (x: string) => env.ethers.getBytes(x), canon: bytes })),
		),
	});
}
