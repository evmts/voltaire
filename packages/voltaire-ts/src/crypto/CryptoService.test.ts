import { describe, expect, it } from "vitest";
import { voltaireCrypto } from "./CryptoService.js";

describe("Voltaire crypto service", () => {
	it("derives the canonical address and reports invalid scalar and message hex separately", () => {
		const key = `0x${"0".repeat(63)}1` as const;
		expect(voltaireCrypto.addressFromPrivateKey(key)).toEqual({
			ok: true,
			value: "0x7e5f4552091a69125d5dfcb7b8c2659029395bdf",
		});
		expect(
			voltaireCrypto.addressFromPrivateKey(`0x${"00".repeat(32)}`),
		).toMatchObject({
			ok: false,
			error: { _tag: "InvalidPrivateKey" },
		});
		expect(voltaireCrypto.signPersonalMessage(key, "0xz1")).toMatchObject({
			ok: false,
			error: { _tag: "InvalidHex" },
		});
	});
	it("preserves failures and valid negative verification results in the PQ backend", () => {
		expect(voltaireCrypto.mlDsaKeygen("44", new Uint8Array(1))).toMatchObject({
			ok: false,
			error: { _tag: "InvalidCryptoInput" },
		});
		expect(
			voltaireCrypto.mlDsaVerify(
				"44",
				new Uint8Array(),
				new Uint8Array(),
				new Uint8Array(),
			),
		).toEqual({
			ok: true,
			value: false,
		});
	});
});
