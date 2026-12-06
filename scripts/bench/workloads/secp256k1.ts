import { hash as keccakTs } from "../../../packages/voltaire-ts/src/crypto/Keccak256/hash.js";
import { derivePublicKey } from "../../../packages/voltaire-ts/src/crypto/Secp256k1/derivePublicKey.js";
import { recoverPublicKey } from "../../../packages/voltaire-ts/src/crypto/Secp256k1/recoverPublicKey.js";
import { sign } from "../../../packages/voltaire-ts/src/crypto/Secp256k1/sign.js";
import { verify } from "../../../packages/voltaire-ts/src/crypto/Secp256k1/verify.js";
import { bool } from "../canon.ts";
import { EDGE_PRIVATE_KEYS, filled, seededBytes, seededPrivateKey } from "../corpus.ts";
import type { Env } from "../env.ts";
import { type AnyWorkload, defineWorkload } from "../types.ts";
import { hex, must, pub65, sig65, slot, slots } from "./helpers.ts";

type Hex = `0x${string}`;

export interface SignInput {
	priv: Uint8Array;
	privHex: Hex;
	hash: Uint8Array;
	hashHex: Hex;
}

export interface SigFixture extends SignInput {
	r: Uint8Array;
	s: Uint8Array;
	yParity: number;
	pub64: Uint8Array;
}

/** 100 (key, digest) pairs: edge keys (1, 2, n-1, n-2, 2^128), edge digests (0, 0xff…ff ≥ n), seeded rest. */
export function signInputs(): SignInput[] {
	return Array.from({ length: 100 }, (_, i) => {
		const priv = i < EDGE_PRIVATE_KEYS.length ? EDGE_PRIVATE_KEYS[i] : seededPrivateKey(0x50000 + i);
		const hash = i === 5 ? filled(32, 0) : i === 6 ? filled(32, 0xff) : keccakTs(seededBytes(32, 0x60000 + i));
		return { priv, privHex: hex(priv), hash, hashHex: hex(hash) };
	});
}

/** Fixtures signed with Voltaire TS (the sign workload itself proves those signatures match every other impl). */
let fixtureCache: SigFixture[] | null = null;
export function sigFixtures(): SigFixture[] {
	fixtureCache ??= signInputs().map((x) => {
		const sig = sign(x.hash as never, x.priv as never) as { r: Uint8Array; s: Uint8Array; v: number };
		const pub64 = derivePublicKey(x.priv as never) as Uint8Array;
		return { ...x, r: sig.r, s: sig.s, yParity: sig.v >= 27 ? sig.v - 27 : sig.v, pub64 };
	});
	return fixtureCache;
}

const tsSig = (x: SigFixture) => ({ r: x.r, s: x.s, v: 27 + x.yParity });
/** viem / ethers / ox 1.x signature shape: 32-byte hex r, s plus yParity. */
const hexSig = (x: SigFixture) => ({ r: hex(x.r), s: hex(x.s), yParity: x.yParity });

export function signWorkload(env: Env): AnyWorkload {
	const corpus = signInputs();
	type S = { r: unknown; s: unknown; v?: unknown; yParity?: unknown };
	const c = (o: unknown) => sig65((o as S).r, (o as S).s, (o as S).yParity ?? (o as S).v);
	return defineWorkload<SignInput>({
		id: "secp256k1-sign-batch-100", title: "Secp256k1 ECDSA Sign (Batch 100)", category: "Cryptography", unit: "batch/s",
		description: "Sign 100 distinct 32-byte digests with RFC 6979 deterministic secp256k1 ECDSA (1 batch = 100 signatures). Output compared as r ‖ s ‖ yParity (v 27/28 normalized to 0/1).",
		corpus, bench: [corpus],
		impls: slots<SignInput>(
			slot(env, "ts", () => ({ run: (x: SignInput) => sign(x.hash as never, x.priv as never), canon: c })),
			slot(env, "wasm", () => ({ run: (x: SignInput) => must(env.wasm, "wasm").secp256k1Sign(x.hash, x.priv), canon: c, note: "ReleaseSmall" })),
			slot(env, "native", () => ({ run: (x: SignInput) => must(env.native, "native").Secp256k1.sign(x.hash as never, x.priv as never), canon: c })),
			slot(env, "viem", () => ({ run: (x: SignInput) => env.viemAccounts.sign({ hash: x.hashHex, privateKey: x.privHex }), canon: c, note: "async API" })),
			slot(env, "ox", () => ({ run: (x: SignInput) => env.ox.Secp256k1.sign({ payload: x.hashHex, privateKey: x.privHex }), canon: c })),
			slot(env, "ethers", () => ({ run: (x: SignInput) => new env.ethers.SigningKey(x.privHex).sign(x.hashHex), canon: c, note: "SigningKey per call" })),
		),
	});
}

/** Recovery fixtures plus two invalid signatures (r = 0, s = 0) every impl must reject. */
function recoverCorpus(): SigFixture[] {
	const fx = sigFixtures();
	return [...fx, { ...fx[7], r: filled(32, 0) }, { ...fx[8], s: filled(32, 0) }];
}

export function recoverWorkload(env: Env): AnyWorkload {
	const corpus = recoverCorpus();
	const compact = (x: SigFixture) => hex(Uint8Array.of(...x.r, ...x.s, 27 + x.yParity));
	return defineWorkload<SigFixture>({
		id: "secp256k1-recover-batch-100", title: "Secp256k1 recoverPublicKey / ecrecover (Batch 100)",
		category: "Cryptography", unit: "batch/s",
		description: "Recover uncompressed secp256k1 public keys for 100 distinct ECDSA signatures (1 batch = 100 recoveries). Output compared as 0x04 ‖ x ‖ y.",
		corpus, bench: [corpus.slice(0, 100)],
		impls: slots<SigFixture>(
			slot(env, "ts", () => ({ run: (x: SigFixture) => recoverPublicKey(tsSig(x) as never, x.hash as never), canon: pub65 })),
			slot(env, "wasm", () => ({ run: (x: SigFixture) => must(env.wasm, "wasm").secp256k1RecoverPubkey(x.hash, x.r, x.s, x.yParity), canon: pub65, note: "ReleaseSmall" })),
			slot(env, "native", () => ({ run: (x: SigFixture) => must(env.native, "native").Secp256k1.recoverPublicKey(tsSig(x) as never, x.hash as never), canon: pub65 })),
			slot(env, "viem", () => ({ run: (x: SigFixture) => env.viem.recoverPublicKey({ hash: x.hashHex, signature: compact(x) }), canon: pub65, note: "async API" })),
			slot(env, "ox", () => ({ run: (x: SigFixture) => env.ox.PublicKey.toHex(env.ox.Secp256k1.recoverPublicKey({ payload: x.hashHex, signature: hexSig(x) })), canon: pub65 })),
			slot(env, "ethers", () => ({ run: (x: SigFixture) => env.ethers.SigningKey.recoverPublicKey(x.hashHex, hexSig(x)), canon: pub65 })),
		),
	});
}

/** Valid signatures, then the same signatures against a digest with one flipped bit (must verify false). */
function verifyCorpus(): (SigFixture & { pubHex: Hex })[] {
	const fx = sigFixtures().map((x) => ({ ...x, pubHex: hex(Uint8Array.of(4, ...x.pub64)) }));
	const bad = fx.slice(0, 32).map((x) => {
		const hash = Uint8Array.from(x.hash);
		hash[31] ^= 1;
		return { ...x, hash, hashHex: hex(hash) };
	});
	return [...fx, ...bad];
}

export function verifyWorkload(env: Env): AnyWorkload {
	type V = SigFixture & { pubHex: Hex };
	const corpus = verifyCorpus();
	return defineWorkload<V>({
		id: "secp256k1-verify-batch-100", title: "Secp256k1 ECDSA Verify (Batch 100)", category: "Cryptography", unit: "batch/s",
		description: "Verify 100 secp256k1 signatures against uncompressed public keys; parity corpus adds 32 wrong-digest cases. viem and ethers expose no raw public-key verify.",
		corpus, bench: [corpus.slice(0, 100)],
		impls: slots<V>(
			slot(env, "ts", () => ({ run: (x: V) => verify(tsSig(x) as never, x.hash as never, x.pub64 as never), canon: bool })),
			slot(env, "wasm", () => ({ run: (x: V) => must(env.wasm, "wasm").secp256k1Verify(x.hash, x.r, x.s, x.pub64), canon: bool, note: "ReleaseSmall" })),
			slot(env, "native", () => ({ run: (x: V) => must(env.native, "native").Secp256k1.verify(tsSig(x) as never, x.hash as never, x.pub64 as never), canon: bool })),
			slot(env, "ox", () => ({
				run: (x: V) => env.ox.Secp256k1.verify({ payload: x.hashHex, publicKey: env.ox.PublicKey.from(x.pubHex), signature: hexSig(x) }),
				canon: bool,
			})),
		),
	});
}
