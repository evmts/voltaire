import { describe, expect, it } from "vitest";
import { LeanSphincs } from "./LeanSphincs/index.js";
import { MlDsa, MlDsa44, MlDsa65, MlDsa87 } from "./MlDsa/index.js";
import { MlKem, MlKem512, MlKem768, MlKem1024 } from "./MlKem/index.js";

describe("Post-Quantum Cryptography (ML-DSA, ML-KEM, LeanSphincs)", () => {
	it("ML-DSA-44/65/87 deterministic keygen, sign, verify, context isolation, and address derivation", () => {
		const msg = new TextEncoder().encode(
			"Authorize EIP-8141 post-quantum frame",
		);
		const ctx = new TextEncoder().encode("ethereum-pq-v1");
		const wrongCtx = new TextEncoder().encode("wrong-ctx");

		for (const scheme of [MlDsa44, MlDsa65, MlDsa87]) {
			const seed = new Uint8Array(32).fill(0x42);
			const kp = scheme.keygen(seed);
			expect(kp.publicKey.length).toBe(scheme.publicKeyLength);
			expect(kp.secretKey.length).toBe(scheme.secretKeyLength);

			const sig = scheme.sign(msg, kp.secretKey, ctx, false);
			expect(sig.length).toBe(scheme.signatureLength);
			expect(scheme.verify(sig, msg, kp.publicKey, ctx)).toBe(true);
			expect(scheme.verify(sig, msg, kp.publicKey, wrongCtx)).toBe(false);
			expect(
				scheme.verify(
					sig,
					new TextEncoder().encode("tampered"),
					kp.publicKey,
					ctx,
				),
			).toBe(false);

			const tamperedSig = new Uint8Array(sig);
			tamperedSig[10] = (tamperedSig[10] ?? 0) ^ 0x01;
			expect(scheme.verify(tamperedSig, msg, kp.publicKey, ctx)).toBe(false);

			const addr = scheme.deriveAddress(kp.publicKey);
			expect(addr).toMatch(/^0x[0-9a-f]{40}$/);
			expect(MlDsa.forLevel(scheme.level)).toBe(scheme);
		}
	});

	it("ML-KEM-512/768/1024 encapsulate and decapsulate with implicit rejection", () => {
		for (const scheme of [MlKem512, MlKem768, MlKem1024]) {
			const seed = new Uint8Array(64).fill(0x55);
			const encapsSeed = new Uint8Array(32).fill(0xaa);
			const kp = scheme.keygen(seed);
			expect(kp.publicKey.length).toBe(scheme.publicKeyLength);
			expect(kp.secretKey.length).toBe(scheme.secretKeyLength);

			const { cipherText, sharedSecret } = scheme.encapsulate(
				kp.publicKey,
				encapsSeed,
			);
			expect(cipherText.length).toBe(scheme.cipherTextLength);
			expect(sharedSecret.length).toBe(32);

			const recovered = scheme.decapsulate(cipherText, kp.secretKey);
			expect(recovered).toEqual(sharedSecret);

			const badCt = new Uint8Array(cipherText);
			badCt[0] = (badCt[0] ?? 0) ^ 0xff;
			const rejected = scheme.decapsulate(badCt, kp.secretKey);
			expect(rejected).not.toEqual(sharedSecret);
			expect(MlKem.forLevel(scheme.level)).toBe(scheme);
		}
	});

	it("LeanSphincs 128f and 128s sign, verify, tamper rejection, and address derivation", () => {
		const seed = new Uint8Array(48);
		for (let i = 0; i < seed.length; i++) seed[i] = i + 1;
		const msg = new TextEncoder().encode("Hegota EIP-8141 post-quantum frame");

		for (const preset of ["128f", "128s"] as const) {
			const kp = LeanSphincs.keygen(seed, preset);
			expect(kp.publicKey.length).toBe(32);
			expect(kp.secretKey.length).toBe(64);

			const sig = LeanSphincs.sign(msg, kp.secretKey, preset);
			expect(sig.length).toBe(LeanSphincs.PRESETS[preset].sigBytes);
			expect(LeanSphincs.verify(sig, msg, kp.publicKey, preset)).toBe(true);
			expect(
				LeanSphincs.verify(
					sig,
					new TextEncoder().encode("tampered message"),
					kp.publicKey,
					preset,
				),
			).toBe(false);

			const badSig = new Uint8Array(sig);
			const mid = Math.floor(sig.length / 2);
			badSig[mid] = (badSig[mid] ?? 0) ^ 0x80;
			expect(LeanSphincs.verify(badSig, msg, kp.publicKey, preset)).toBe(false);

			const addr = LeanSphincs.deriveAddress(kp.publicKey);
			expect(addr).toMatch(/^0x[0-9a-f]{40}$/);
			if (preset === "128f") {
				expect(sig.length).toBe(17088);
				expect(addr).toBe("0xc68dfdd3a279a0a57bae698d1841284ae1a7dfb1");
			} else {
				expect(sig.length).toBe(13168);
				expect(addr).toBe("0x447db989868dc7f8a3a08741720e6146ef177e99");
			}
			// Unknown preset must fail closed with false (never throw)
			expect(
				LeanSphincs.verify(
					sig,
					msg,
					kp.publicKey,
					"invalid" as unknown as "128f",
				),
			).toBe(false);
		}
	});
});
