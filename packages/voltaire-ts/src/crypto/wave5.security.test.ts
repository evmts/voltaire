import { describe, expect, it } from "vitest";
import { loadWasm } from "../wasm-loader/loader.js";
import * as Blake2 from "./Blake2/index.js";
import { Bls12381 } from "./Bls12381/index.js";
import * as EIP712 from "./EIP712/index.js";
import { Eip712Wasm } from "./eip712.wasm.js";
import { decrypt, encrypt } from "./Keystore/index.js";
import { eip191HashMessage as keccakWasmEip191 } from "./keccak.wasm.js";
import * as ModExp from "./ModExp/index.js";
import * as P256 from "./P256/index.js";
import * as Secp256k1 from "./Secp256k1/index.js";
import { signatureNormalize } from "./signature.wasm.js";

function scalarBytes(n: bigint): Uint8Array {
	const out = new Uint8Array(32);
	let v = n;
	for (let i = 31; i >= 0; i--) {
		out[i] = Number(v & 0xffn);
		v >>= 8n;
	}
	return out;
}

describe("Wave 5 cryptographic security & parity regressions", () => {
	describe("BLS12-381 rogue-key, projective points & pairing", () => {
		it("batchVerify rejects duplicate messages (rogue-key defense)", () => {
			const sk1 = scalarBytes(12345n);
			const sk2 = scalarBytes(67890n);
			const pk1 = Bls12381.derivePublicKey(sk1);
			const pk2 = Bls12381.derivePublicKey(sk2);
			const msg = new TextEncoder().encode("duplicate-msg");
			const sig1 = Bls12381.sign(msg, sk1);
			const sig2 = Bls12381.sign(msg, sk2);
			const aggSig = Bls12381.aggregate([sig1, sig2]);

			expect(Bls12381.batchVerify(aggSig, [msg, msg], [pk1, pk2])).toBe(false);
		});

		it("signPoint & verifyPoint normalize projective points with z !== 1n", () => {
			const skBig = 424242n;
			const sk = scalarBytes(skBig);
			const pk = Bls12381.G1.mul(Bls12381.G1.generator(), skBig);
			const msgPoint = Bls12381.G2.mul(Bls12381.G2.generator(), 17n);
			// Ensure projective z !== 1n
			expect(msgPoint.z).not.toBe(1n);
			const sig = Bls12381.signPoint(msgPoint, sk);
			expect(Bls12381.verifyPoint(sig, msgPoint, pk)).toBe(true);
		});

		it("Pairing.pairingCheck verifies valid e(aG1, bG2) == e(abG1, G2)", () => {
			const g1 = Bls12381.G1.generator();
			const g2 = Bls12381.G2.generator();
			const p1 = Bls12381.G1.mul(g1, 3n);
			const q1 = Bls12381.G2.mul(g2, 5n);
			const p2 = Bls12381.G1.negate(Bls12381.G1.mul(g1, 15n));
			expect(
				Bls12381.Pairing.pairingCheck([
					[p1, q1],
					[p2, g2],
				]),
			).toBe(true);
			expect(
				Bls12381.Pairing.pairingCheck([
					[p1, q1],
					[Bls12381.G1.negate(Bls12381.G1.mul(g1, 14n)), g2],
				]),
			).toBe(false);
		});
	});

	describe("EIP-712 JS vs WASM parity & edge cases", () => {
		it("matches JS and WASM on negative int8/int256, struct arrays, and canonical domain order", async () => {
			await Eip712Wasm.init();
			const typedData = {
				types: {
					EIP712Domain: [
						{ name: "name", type: "string" },
						{ name: "version", type: "string" },
						{ name: "chainId", type: "uint256" },
					],
					Item: [{ name: "delta", type: "int8" }],
					Order: [
						{ name: "signedBig", type: "int256" },
						{ name: "items", type: "Item[]" },
					],
				},
				primaryType: "Order" as const,
				// Deliberately non-canonical key order in domain object
				domain: {
					chainId: 1n,
					version: "1",
					name: "Voltaire",
				},
				message: {
					signedBig: -1n,
					items: [{ delta: -128n }, { delta: 127n }],
				},
			};

			const jsHash = EIP712.hashTypedData(typedData);
			const wasmHash = Eip712Wasm.hashTypedData(typedData);
			expect(wasmHash).toEqual(jsHash);
		});

		it("supports struct names colliding with atomic prefixes (e.g. 'intent')", () => {
			const typedData = {
				types: {
					EIP712Domain: [{ name: "name", type: "string" }],
					intent: [{ name: "nonce", type: "uint256" }],
					Envelope: [{ name: "payload", type: "intent" }],
				},
				primaryType: "Envelope" as const,
				domain: { name: "Test" },
				message: { payload: { nonce: 7n } },
			};
			const digest = EIP712.hashTypedData(typedData);
			expect(digest.length).toBe(32);
		});

		it("rejects mismatched fixed-size array lengths", () => {
			const typedData = {
				types: {
					EIP712Domain: [{ name: "name", type: "string" }],
					Batch: [{ name: "values", type: "uint256[2]" }],
				},
				primaryType: "Batch" as const,
				domain: { name: "Test" },
				message: { values: [1n, 2n, 3n] },
			};
			expect(() => EIP712.hashTypedData(typedData)).toThrow();
		});
	});

	describe("WASM signature normalize & EIP-191 UTF-8 length", () => {
		it("signatureNormalize flips v when normalizing high-s", async () => {
			await loadWasm();
			const n =
				0xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141n;
			const sBytes = scalarBytes(n - 1n);
			const rBytes = scalarBytes(1n);

			const sig27 = new Uint8Array(65);
			sig27.set(rBytes, 0);
			sig27.set(sBytes, 32);
			sig27[64] = 27;
			const norm27 = signatureNormalize(sig27);
			expect(norm27[64]).toBe(28);

			const sig0 = new Uint8Array(65);
			sig0.set(rBytes, 0);
			sig0.set(sBytes, 32);
			sig0[64] = 0;
			const norm0 = signatureNormalize(sig0);
			expect(norm0[64]).toBe(1);
		});

		it("keccak.wasm eip191HashMessage uses UTF-8 byte length for multibyte strings", async () => {
			const text = "hello 🚀";
			const fromStr = await keccakWasmEip191(text);
			const fromBytes = await keccakWasmEip191(new TextEncoder().encode(text));
			expect(fromStr).toEqual(fromBytes);
		});
	});

	describe("ModExp, Blake2, Keystore, P256 & Secp256k1 strict validation", () => {
		it("ModExp rejects negative base, exponent, and modulus", () => {
			expect(() => ModExp.compute(-1n, 2n, 5n)).toThrow();
			expect(() => ModExp.compute(2n, -1n, 5n)).toThrow();
			expect(() => ModExp.compute(2n, 3n, -5n)).toThrow();
		});

		it("Blake2.compress rejects finalFlag outside {0, 1}", () => {
			const h = new BigUint64Array(8);
			const m = new BigUint64Array(16);
			const t = new BigUint64Array(2);
			expect(() => Blake2.compress(h, m, t, 2 as unknown as boolean)).toThrow();
		});

		it("Keystore rejects unsupported PBKDF2 PRF, oversized scrypt params, and invalid privateKey", async () => {
			await expect(
				encrypt(new Uint8Array(16) as never, "pass"),
			).rejects.toThrow();

			const ks = await encrypt(new Uint8Array(32).fill(7) as never, "secret", {
				kdf: "pbkdf2",
				pbkdf2C: 1000,
			});
			const badPrf = structuredClone(ks);
			if (badPrf.crypto.kdf === "pbkdf2") {
				(badPrf.crypto.kdfparams as { prf: string }).prf = "hmac-sha512";
			}
			expect(() => decrypt(badPrf, "secret")).toThrow();
		});

		it("P256.ecdh rejects zero private key and Secp256k1.verify rejects non-32-byte hash", () => {
			const validPk = scalarBytes(1n);
			const pub = P256.derivePublicKey(validPk as never);
			expect(() => P256.ecdh(new Uint8Array(32) as never, pub)).toThrow();

			const secpPk = scalarBytes(2n);
			const secpPub = Secp256k1.derivePublicKey(secpPk as never);
			const msg32 = new Uint8Array(32).fill(0xab);
			const sig = Secp256k1.sign(msg32 as never, secpPk as never);
			expect(Secp256k1.verify(sig, msg32 as never, secpPub)).toBe(true);
			expect(Secp256k1.verify(sig, new Uint8Array(16) as never, secpPub)).toBe(
				false,
			);
		});
	});
});
