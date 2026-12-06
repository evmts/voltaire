import { describe, expect, it } from "vitest";
import { LeanSphincs } from "./LeanSphincs/index.js";
import { MlDsa, MlDsa44, MlDsa65, MlDsa87 } from "./MlDsa/index.js";
import { MlKem, MlKem512, MlKem768, MlKem1024 } from "./MlKem/index.js";

function toHex(bytes: Uint8Array): string {
	return Array.from(bytes)
		.map((b) => b.toString(16).padStart(2, "0"))
		.join("");
}

describe("Post-Quantum Cryptography (ML-DSA, ML-KEM, LeanSphincs)", () => {
	describe("ML-DSA (FIPS-204)", () => {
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

		it("matches Zig ml_dsa.zig cross-language ML-DSA-44 vector byte-for-byte", () => {
			const seed = new Uint8Array(32).fill(0x42);
			const kp = MlDsa44.keygen(seed);
			const msg = new TextEncoder().encode(
				"Authorize EIP-8141 post-quantum frame",
			);
			const ctx = new TextEncoder().encode("ethereum-pq-v1");
			const sig = MlDsa44.sign(msg, kp.secretKey, ctx, false);

			expect(toHex(kp.publicKey.subarray(0, 32))).toBe(
				"dfab4158c8952a54f8bd019ae3ccba701bd8f0baf78e308d71c2b6a7f95a7066",
			);
			expect(toHex(sig.subarray(0, 32))).toBe(
				"0cc331fea3a8396ea10d09a9a0e9d7eeaf5be1b288a8e5d63e540187b6a0eec3",
			);
			expect(MlDsa44.deriveAddress(kp.publicKey)).toBe(
				"0x933ea84fa7cbc18aad1f5006ca7b11f0cb6a3357",
			);
		});

		it("supports empty messages, max 255-byte context, and hedged signing", () => {
			const seed = new Uint8Array(32).fill(0x11);
			const kp = MlDsa44.keygen(seed);
			const empty = new Uint8Array(0);
			const maxCtx = new Uint8Array(255).fill(0x61);

			const sigEmpty = MlDsa44.sign(empty, kp.secretKey, undefined, false);
			expect(MlDsa44.verify(sigEmpty, empty, kp.publicKey)).toBe(true);
			expect(MlDsa44.verify(sigEmpty, empty, kp.publicKey, empty)).toBe(true);

			const sigMaxCtx = MlDsa44.sign(empty, kp.secretKey, maxCtx, false);
			expect(MlDsa44.verify(sigMaxCtx, empty, kp.publicKey, maxCtx)).toBe(true);
			expect(MlDsa44.verify(sigMaxCtx, empty, kp.publicKey)).toBe(false);

			const sigDet1 = MlDsa44.sign(empty, kp.secretKey, undefined, false);
			const sigDet2 = MlDsa44.sign(empty, kp.secretKey, undefined, false);
			expect(sigDet1).toEqual(sigDet2);

			const entropyA = new Uint8Array(32).fill(0xaa);
			const entropyB = new Uint8Array(32).fill(0xbb);
			const sigHedgedA = MlDsa44.sign(empty, kp.secretKey, undefined, entropyA);
			const sigHedgedB = MlDsa44.sign(empty, kp.secretKey, undefined, entropyB);
			expect(sigHedgedA).not.toEqual(sigHedgedB);
			expect(MlDsa44.verify(sigHedgedA, empty, kp.publicKey)).toBe(true);
			expect(MlDsa44.verify(sigHedgedB, empty, kp.publicKey)).toBe(true);
		});

		it("generates distinct random keypairs and rejects invalid lengths/contexts", () => {
			const kp1 = MlDsa44.keygen();
			const kp2 = MlDsa44.keygen();
			expect(kp1.publicKey).not.toEqual(kp2.publicKey);

			expect(() => MlDsa44.keygen(new Uint8Array(31))).toThrow(RangeError);
			expect(() => MlDsa44.keygen(new Uint8Array(33))).toThrow(RangeError);

			const msg = new Uint8Array([1, 2, 3]);
			expect(() => MlDsa44.sign(msg, new Uint8Array(10))).toThrow(RangeError);
			const tooLongCtx = new Uint8Array(256).fill(0x61);
			expect(() => MlDsa44.sign(msg, kp1.secretKey, tooLongCtx)).toThrow(
				RangeError,
			);
			expect(() => MlDsa44.deriveAddress(new Uint8Array(32))).toThrow(
				RangeError,
			);

			const sig = MlDsa44.sign(msg, kp1.secretKey, undefined, false);
			expect(MlDsa44.verify(sig, msg, kp1.publicKey, tooLongCtx)).toBe(false);
			expect(MlDsa44.verify(sig.subarray(0, 100), msg, kp1.publicKey)).toBe(
				false,
			);
			expect(MlDsa44.verify(sig, msg, kp1.publicKey.subarray(0, 100))).toBe(
				false,
			);
			// Cross-level rejection
			expect(MlDsa65.verify(sig, msg, kp1.publicKey)).toBe(false);
		});
	});

	describe("ML-KEM (FIPS-203)", () => {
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
				const rejected1 = scheme.decapsulate(badCt, kp.secretKey);
				const rejected2 = scheme.decapsulate(badCt, kp.secretKey);
				expect(rejected1.length).toBe(32);
				expect(rejected1).not.toEqual(sharedSecret);
				// Implicit rejection is deterministic for a given (ct, sk)
				expect(rejected1).toEqual(rejected2);
				expect(MlKem.forLevel(scheme.level)).toBe(scheme);
			}
		});

		it("supports random keygen/encapsulate and rejects wrong keys or invalid lengths", () => {
			for (const scheme of [MlKem512, MlKem768, MlKem1024]) {
				const kpA = scheme.keygen();
				const kpB = scheme.keygen();
				expect(kpA.publicKey).not.toEqual(kpB.publicKey);

				const { cipherText, sharedSecret } = scheme.encapsulate(kpA.publicKey);
				expect(scheme.decapsulate(cipherText, kpA.secretKey)).toEqual(
					sharedSecret,
				);
				// Decapsulating with a different secret key produces implicit rejection secret
				expect(scheme.decapsulate(cipherText, kpB.secretKey)).not.toEqual(
					sharedSecret,
				);

				expect(() => scheme.keygen(new Uint8Array(63))).toThrow(RangeError);
				expect(() => scheme.encapsulate(new Uint8Array(10))).toThrow(
					RangeError,
				);
				expect(() =>
					scheme.encapsulate(kpA.publicKey, new Uint8Array(31)),
				).toThrow(RangeError);
				expect(() =>
					scheme.decapsulate(new Uint8Array(10), kpA.secretKey),
				).toThrow(RangeError);
				expect(() =>
					scheme.decapsulate(cipherText, new Uint8Array(10)),
				).toThrow(RangeError);
			}
		});
	});

	describe("LeanSphincs (Keccak-256 Stateless Hash Signatures)", () => {
		const assertLeanSphincsPreset = (preset: "128f" | "128s") => {
			const seed = new Uint8Array(48);
			for (let i = 0; i < seed.length; i++) seed[i] = i + 1;
			const msg = new TextEncoder().encode(
				"Hegota EIP-8141 post-quantum frame",
			);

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

			// Tamper in R prefix, FORS section, hypertree section, and final byte
			for (const pos of [0, 32, Math.floor(sig.length / 2), sig.length - 1]) {
				const badSig = new Uint8Array(sig);
				badSig[pos] = (badSig[pos] ?? 0) ^ 0x80;
				expect(LeanSphincs.verify(badSig, msg, kp.publicKey, preset)).toBe(
					false,
				);
			}

			// Tamper in pkSeed and pkRoot
			for (const pos of [0, 16, 31]) {
				const badPk = new Uint8Array(kp.publicKey);
				badPk[pos] = (badPk[pos] ?? 0) ^ 0x01;
				expect(LeanSphincs.verify(sig, msg, badPk, preset)).toBe(false);
			}

			const addr = LeanSphincs.deriveAddress(kp.publicKey);
			expect(addr).toMatch(/^0x[0-9a-f]{40}$/);
			if (preset === "128f") {
				expect(sig.length).toBe(17088);
				expect(toHex(kp.publicKey)).toBe(
					"2122232425262728292a2b2c2d2e2f30df886f69cb0862f5736aa1637d9befd9",
				);
				expect(toHex(sig.subarray(0, 32))).toBe(
					"3077bc095ad3be1e3c414b5ce38404e1bc689f229e7b43dafa7442ec55c449a2",
				);
				expect(addr).toBe("0xc68dfdd3a279a0a57bae698d1841284ae1a7dfb1");
				// Cross-preset domain separation
				expect(LeanSphincs.verify(sig, msg, kp.publicKey, "128s")).toBe(false);
			} else {
				expect(sig.length).toBe(13168);
				expect(toHex(kp.publicKey)).toBe(
					"2122232425262728292a2b2c2d2e2f30c3ccd0c3b9c20567079f7e279f9b43e2",
				);
				expect(toHex(sig.subarray(0, 32))).toBe(
					"8b0d7c69060c4075d145554f3c3002f66c665421a295c3b1c8ed8645df96776e",
				);
				expect(addr).toBe("0x447db989868dc7f8a3a08741720e6146ef177e99");
				expect(LeanSphincs.verify(sig, msg, kp.publicKey, "128f")).toBe(false);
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
		};

		it("LeanSphincs 128f signs, verifies, matches Zig vectors, and rejects tampering", () => {
			assertLeanSphincsPreset("128f");
		}, 60_000);

		it("LeanSphincs 128s signs, verifies, matches Zig vectors, and rejects tampering", () => {
			assertLeanSphincsPreset("128s");
		}, 120_000);

		it("supports empty messages, hedged optRand signing, and rejects invalid arguments", () => {
			const seed = new Uint8Array(48).fill(0x33);
			const kp = LeanSphincs.keygen(seed, "128f");
			const empty = new Uint8Array(0);

			const sigDet = LeanSphincs.sign(empty, kp.secretKey, "128f");
			expect(LeanSphincs.verify(sigDet, empty, kp.publicKey, "128f")).toBe(
				true,
			);

			const optRand = new Uint8Array(16).fill(0xfe);
			const sigHedged = LeanSphincs.sign(empty, kp.secretKey, "128f", optRand);
			expect(sigHedged).not.toEqual(sigDet);
			expect(LeanSphincs.verify(sigHedged, empty, kp.publicKey, "128f")).toBe(
				true,
			);

			// Invalid lengths & presets
			expect(() => LeanSphincs.keygen(new Uint8Array(47), "128f")).toThrow(
				RangeError,
			);
			expect(() =>
				LeanSphincs.keygen(seed, "bad" as unknown as "128f"),
			).toThrow(RangeError);
			expect(() => LeanSphincs.sign(empty, new Uint8Array(63), "128f")).toThrow(
				RangeError,
			);
			expect(() =>
				LeanSphincs.sign(empty, kp.secretKey, "128f", new Uint8Array(15)),
			).toThrow(RangeError);
			expect(() =>
				LeanSphincs.sign(empty, kp.secretKey, "bad" as unknown as "128f"),
			).toThrow(RangeError);
			expect(() => LeanSphincs.deriveAddress(new Uint8Array(31))).toThrow(
				RangeError,
			);
			expect(
				LeanSphincs.verify(
					sigDet.subarray(0, sigDet.length - 1),
					empty,
					kp.publicKey,
					"128f",
				),
			).toBe(false);
			expect(
				LeanSphincs.verify(sigDet, empty, kp.publicKey.subarray(0, 31), "128f"),
			).toBe(false);
		}, 60_000);
	});
});
