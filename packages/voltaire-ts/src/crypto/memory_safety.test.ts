import { describe, expect, it } from "vitest";
import { keccak256String } from "../primitives/Hash/index.js";
import { fromBytes as privateKey } from "../primitives/PrivateKey/fromBytes.js";
import * as Keccak256 from "./Keccak256/index.js";
import * as Secp256k1 from "./Secp256k1/index.js";

function exampleKey() {
	const key = new Uint8Array(32);
	key[31] = 1;
	return privateKey(key);
}

// These checks observe buffer ownership and results under repeated use.
// Internal allocation and erasure are outside the JavaScript API.
describe("Buffer ownership", () => {
	it("keeps the public key intact when the caller clears its input", () => {
		const key = exampleKey();
		const publicKey = Secp256k1.derivePublicKey(key);
		const expected = publicKey.slice();
		key.fill(0);

		expect(publicKey).toEqual(expected);
		expect(Secp256k1.isValidPublicKey(publicKey)).toBe(true);
	});

	it("does not reuse a caller's previous output buffer", () => {
		const key = privateKey(Uint8Array.from({ length: 32 }, (_, i) => i + 1));
		const original = key.slice();
		const first = Secp256k1.derivePublicKey(key);
		const expected = first.slice();
		first.fill(0);

		const second = Secp256k1.derivePublicKey(key);
		expect(second).toEqual(expected);
		expect(first).toEqual(new Uint8Array(64));
		expect(key).toEqual(original);
	});

	it("derives a valid public key for a large scalar", () => {
		const key = new Uint8Array(32).fill(0xff);
		key[0] = 0x7f;
		const publicKey = Secp256k1.derivePublicKey(privateKey(key));
		expect(Secp256k1.isValidPublicKey(publicKey)).toBe(true);
	});
});

describe("Repeated operations", () => {
	it("derives the same public key across 1,000 calls", () => {
		const key = exampleKey();
		const expected = Secp256k1.derivePublicKey(key).slice();
		for (let i = 0; i < 1000; i++) {
			expect(Secp256k1.derivePublicKey(key)).toEqual(expected);
		}
	});

	it("recovers the same signer from 1,000 distinct messages", () => {
		const key = exampleKey();
		const publicKey = Secp256k1.derivePublicKey(key);
		for (let i = 0; i < 1000; i++) {
			const message = keccak256String(`message ${i}`);
			const signature = Secp256k1.sign(message, key);
			expect(Secp256k1.isValidSignature(signature)).toBe(true);
			expect(Secp256k1.recoverPublicKey(signature, message)).toEqual(publicKey);
		}
	});

	it("verifies the same signature across 1,000 calls", () => {
		const key = exampleKey();
		const publicKey = Secp256k1.derivePublicKey(key);
		const message = keccak256String("test");
		const signature = Secp256k1.sign(message, key);
		for (let i = 0; i < 1000; i++) {
			expect(Secp256k1.verify(signature, message, publicKey)).toBe(true);
		}
	});

	it("validates the same point across 10,000 calls", () => {
		const publicKey = Secp256k1.derivePublicKey(exampleKey());
		for (let i = 0; i < 10000; i++) {
			expect(Secp256k1.isValidPublicKey(publicKey)).toBe(true);
		}
	});

	it("retains the first digest across 10,000 reuses of the input buffer", () => {
		const data = new Uint8Array(100);
		const first = Keccak256.hash(data);
		const expected = first.slice();
		for (let i = 0; i < 10000; i++) {
			for (let j = 0; j < data.length; j++) data[j] = (i + j) % 256;
			expect(Keccak256.hash(data)).toHaveLength(32);
		}
		expect(first).toEqual(expected);
	});
});

describe("Malformed input sizes", () => {
	it.each([0, 1, 31, 33, 100, 1000])(
		"rejects a %i-byte private key",
		(size) => {
			expect(Secp256k1.isValidPrivateKey(new Uint8Array(size).fill(1))).toBe(
				false,
			);
		},
	);

	it.each([0, 1, 63, 65, 100, 1000])("rejects a %i-byte public key", (size) => {
		expect(Secp256k1.isValidPublicKey(new Uint8Array(size))).toBe(false);
	});

	it.each([
		[0, 32],
		[32, 0],
		[31, 32],
		[32, 33],
		[100, 100],
	])("rejects signature components of %i and %i bytes", (r, s) => {
		const signature = {
			r: new Uint8Array(r).fill(1),
			s: new Uint8Array(s).fill(1),
			v: 27,
		};
		// @ts-expect-error Malformed input cannot have the branded component types.
		expect(Secp256k1.isValidSignature(signature)).toBe(false);
	});
});
