import { fromSecp256k1 } from "../../../packages/voltaire-ts/src/primitives/Signature/fromSecp256k1.js";
import { toCompact } from "../../../packages/voltaire-ts/src/primitives/Signature/toCompact.js";
import { toHex as sigToHex } from "../../../packages/voltaire-ts/src/primitives/Signature/toHex.js";
import { bytes } from "../canon.ts";
import type { Env } from "../env.ts";
import { type AnyWorkload, defineWorkload } from "../types.ts";
import { hex, must, slot, slots } from "./helpers.ts";
import { type SigFixture, sigFixtures } from "./secp256k1.ts";

const tsSignature = (x: SigFixture) => fromSecp256k1(x.r, x.s, 27 + x.yParity);
const hexSig = (x: SigFixture) => ({ r: hex(x.r), s: hex(x.s), yParity: x.yParity });

/** Real low-s signatures (ethers rejects high-s by design, so high-s inputs are out of scope here). */
export function signatureSerializeWorkload(env: Env): AnyWorkload {
	const corpus = sigFixtures();
	return defineWorkload<SigFixture>({
		id: "signature-serialize-65", title: "Signature Serialize r ‖ s ‖ v (65 B, Batch 100)", category: "Encoding", unit: "batch/s",
		description: "Serialize 100 secp256k1 signatures to the 65-byte r ‖ s ‖ v form with v ∈ {27, 28}. Compared byte-for-byte (v byte included).",
		corpus, bench: [corpus],
		impls: slots<SigFixture>(
			slot(env, "ts", () => ({ run: (x: SigFixture) => sigToHex(tsSignature(x)), canon: bytes })),
			slot(env, "wasm", () => ({ run: (x: SigFixture) => must(env.wasm, "wasm").signatureSerialize(x.r, x.s, 27 + x.yParity, true), canon: bytes, note: "ReleaseSmall" })),
			slot(env, "viem", () => ({ run: (x: SigFixture) => env.viem.serializeSignature(hexSig(x)), canon: bytes })),
			slot(env, "ox", () => ({
				run: (x: SigFixture) => env.ox.Signature.toHex(hexSig(x)),
				canon: bytes,
			})),
			slot(env, "ethers", () => ({ run: (x: SigFixture) => env.ethers.Signature.from(hexSig(x)).serialized, canon: bytes })),
		),
	});
}

export function signatureCompactWorkload(env: Env): AnyWorkload {
	const corpus = sigFixtures();
	return defineWorkload<SigFixture>({
		id: "signature-compact-eip2098", title: "Signature EIP-2098 Compact (64 B, Batch 100)", category: "Encoding", unit: "batch/s",
		description: "Serialize 100 secp256k1 signatures to EIP-2098 compact form r ‖ (yParity << 255 | s).",
		corpus, bench: [corpus],
		impls: slots<SigFixture>(
			slot(env, "ts", () => ({ run: (x: SigFixture) => toCompact(tsSignature(x)), canon: bytes })),
			slot(env, "viem", () => ({
				run: (x: SigFixture) => env.viem.serializeCompactSignature(env.viem.signatureToCompactSignature(hexSig(x))),
				canon: bytes,
			})),
			slot(env, "ethers", () => ({ run: (x: SigFixture) => env.ethers.Signature.from(hexSig(x)).compactSerialized, canon: bytes })),
		),
	});
}
