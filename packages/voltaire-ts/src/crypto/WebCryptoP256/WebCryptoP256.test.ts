import { WebCryptoP256 as OxWebCryptoP256 } from "ox";
import { describe, expect, it } from "vitest";
import * as Hex from "../../primitives/Hex/index.js";
import { CURVE_ORDER, P256 } from "../P256/index.js";
import { SHA256 } from "../SHA256/index.js";
import * as WebCryptoP256 from "./index.js";

const payload = new TextEncoder().encode("transfer 1 ETH");
const toBigInt = (bytes: Uint8Array) => Hex.toBigInt(Hex.fromBytes(bytes));

/** Reads the raw scalar out of an extractable key. */
async function exportScalar(key: CryptoKey): Promise<Uint8Array> {
	const { d } = await crypto.subtle.exportKey("jwk", key);
	return new Uint8Array(Buffer.from(d as string, "base64url"));
}

/** Rewrites a signature as its other valid form, `(r, n - s)`. */
function flipS(signature: Awaited<ReturnType<typeof WebCryptoP256.sign>>) {
	const s = CURVE_ORDER - toBigInt(signature.s);
	return { r: signature.r, s: Hex.toBytes(Hex.fromBigInt(s, 32)) } as never;
}

describe("createKeyPair", () => {
	it("keeps the private key unreadable by default", async () => {
		const { privateKey, publicKey } = await WebCryptoP256.createKeyPair();
		expect(P256.validatePublicKey(publicKey)).toBe(true);
		expect(publicKey.length).toBe(64);
		await expect(crypto.subtle.exportKey("jwk", privateKey)).rejects.toThrow();
	});

	it("exports a private key that matches the public key when extractable", async () => {
		const { privateKey, publicKey } = await WebCryptoP256.createKeyPair({
			extractable: true,
		});
		const scalar = await exportScalar(privateKey);
		expect(P256.derivePublicKey(scalar)).toEqual(publicKey);
	});
});

describe("sign", () => {
	it("signs the SHA-256 hash of the payload, so P256.verify accepts it", async () => {
		const { privateKey, publicKey } = await WebCryptoP256.createKeyPair();
		const signature = await WebCryptoP256.sign({ payload, privateKey });
		expect(P256.verify(signature, SHA256.hash(payload), publicKey)).toBe(true);
		expect(P256.verify(signature, SHA256.hash(signature.r), publicKey)).toBe(
			false,
		);
	});

	it("always returns the low-s form", async () => {
		const { privateKey } = await WebCryptoP256.createKeyPair();
		// Web Crypto returns a high s about half the time, so 40 signatures
		// without normalization would all be low once in 2^40 runs.
		const signatures = await Promise.all(
			Array.from({ length: 40 }, () =>
				WebCryptoP256.sign({ payload, privateKey }),
			),
		);
		for (const { s } of signatures) {
			expect(toBigInt(s) <= CURVE_ORDER / 2n).toBe(true);
		}
	});

	it("reads a hex payload as bytes", async () => {
		const { privateKey, publicKey } = await WebCryptoP256.createKeyPair();
		const signature = await WebCryptoP256.sign({
			payload: "0xdeadbeef",
			privateKey,
		});
		const bytes = new Uint8Array([0xde, 0xad, 0xbe, 0xef]);
		expect(
			await WebCryptoP256.verify({ payload: bytes, publicKey, signature }),
		).toBe(true);
		await expect(
			WebCryptoP256.sign({ payload: "deadbeef" as never, privateKey }),
		).rejects.toThrow("missing 0x prefix");
	});

	it("rejects an ECDH key and names the function that makes a usable one", async () => {
		const { privateKey } = await WebCryptoP256.createKeyPairECDH();
		await expect(
			WebCryptoP256.sign({ payload, privateKey }),
		).rejects.toMatchObject({
			name: "InvalidPrivateKeyAlgorithmError",
			message: expect.stringContaining("WebCryptoP256.createKeyPair"),
		});
	});

	it("rejects a key on another curve", async () => {
		const { privateKey } = await crypto.subtle.generateKey(
			{ name: "ECDSA", namedCurve: "P-384" },
			false,
			["sign", "verify"],
		);
		await expect(
			WebCryptoP256.sign({ payload, privateKey }),
		).rejects.toBeInstanceOf(WebCryptoP256.InvalidPrivateKeyAlgorithmError);
	});
});

describe("verify", () => {
	it("accepts a signature made by P256.sign", async () => {
		const key = P256.randomPrivateKey();
		expect(
			await WebCryptoP256.verify({
				payload,
				publicKey: P256.derivePublicKey(key),
				signature: P256.sign(SHA256.hash(payload), key, { lowS: true }),
			}),
		).toBe(true);
	});

	it("rejects another message, another key and a truncated signature", async () => {
		const { privateKey, publicKey } = await WebCryptoP256.createKeyPair();
		const other = await WebCryptoP256.createKeyPair();
		const signature = await WebCryptoP256.sign({ payload, privateKey });
		const valid = { payload, publicKey, signature };
		expect(await WebCryptoP256.verify(valid)).toBe(true);
		expect(await WebCryptoP256.verify({ ...valid, payload: "0x00" })).toBe(
			false,
		);
		expect(
			await WebCryptoP256.verify({ ...valid, publicKey: other.publicKey }),
		).toBe(false);
		expect(
			await WebCryptoP256.verify({
				...valid,
				signature: { r: signature.r, s: signature.s.slice(1) as never },
			}),
		).toBe(false);
	});

	it("rejects the high-s form unless lowS is false", async () => {
		const { privateKey, publicKey } = await WebCryptoP256.createKeyPair();
		const signature = flipS(await WebCryptoP256.sign({ payload, privateKey }));
		const options = { payload, publicKey, signature };
		expect(await WebCryptoP256.verify(options)).toBe(false);
		expect(await WebCryptoP256.verify({ ...options, lowS: false })).toBe(true);
	});

	it("throws for a public key that is the wrong size or off the curve", async () => {
		const { privateKey, publicKey } = await WebCryptoP256.createKeyPair();
		const signature = await WebCryptoP256.sign({ payload, privateKey });
		const offCurve = publicKey.slice();
		offCurve[63] = (offCurve[63] as number) ^ 1;
		for (const bad of [publicKey.slice(1), offCurve, new Uint8Array(64)]) {
			await expect(
				WebCryptoP256.verify({ payload, publicKey: bad, signature }),
			).rejects.toMatchObject({ name: "InvalidPublicKeyError" });
		}
	});
});

describe("getSharedSecret", () => {
	it("gives both parties the secret P256.ecdh computes", async () => {
		const alice = await WebCryptoP256.createKeyPairECDH({ extractable: true });
		const bob = await WebCryptoP256.createKeyPairECDH();
		const secret = await WebCryptoP256.getSharedSecret({
			privateKey: alice.privateKey,
			publicKey: bob.publicKey,
		});
		expect(
			await WebCryptoP256.getSharedSecret({
				privateKey: bob.privateKey,
				publicKey: alice.publicKey,
			}),
		).toEqual(secret);
		expect(
			P256.ecdh(await exportScalar(alice.privateKey), bob.publicKey),
		).toEqual(secret);
	});

	it("rejects an ECDSA key and an invalid public key", async () => {
		const ecdsa = await WebCryptoP256.createKeyPair();
		const ecdh = await WebCryptoP256.createKeyPairECDH();
		await expect(
			WebCryptoP256.getSharedSecret({
				privateKey: ecdsa.privateKey,
				publicKey: ecdh.publicKey,
			}),
		).rejects.toBeInstanceOf(WebCryptoP256.InvalidPrivateKeyAlgorithmError);
		await expect(
			WebCryptoP256.getSharedSecret({
				privateKey: ecdh.privateKey,
				publicKey: new Uint8Array(64),
			}),
		).rejects.toMatchObject({ name: "InvalidPublicKeyError" });
	});
});

describe("ox interoperability", () => {
	it("verifies in both directions", async () => {
		const { privateKey, publicKey } = await WebCryptoP256.createKeyPair();
		const signature = await WebCryptoP256.sign({ payload, privateKey });
		const oxPublicKey = {
			prefix: 4,
			x: Hex.fromBytes(publicKey.slice(0, 32)),
			y: Hex.fromBytes(publicKey.slice(32)),
		};
		expect(
			await OxWebCryptoP256.verify({
				payload,
				publicKey: oxPublicKey as never,
				signature: Hex.fromBytes(
					new Uint8Array([...signature.r, ...signature.s]),
				) as never,
			}),
		).toBe(true);

		const oxSignature = (await OxWebCryptoP256.sign({
			as: "Bytes",
			payload,
			privateKey,
		} as never)) as unknown as Uint8Array;
		expect(
			await WebCryptoP256.verify({
				payload,
				publicKey,
				signature: {
					r: oxSignature.slice(0, 32),
					s: oxSignature.slice(32, 64),
				} as never,
			}),
		).toBe(true);
	});
});
