import { describe, expect, it } from "vitest";
import { BOGOTA, fromString, isAtLeast, OSAKA } from "../Hardfork/index.js";
import {
	decodeClaim,
	decodeKeyedNonce,
	Eip8288Claim,
	encodeClaim,
	encodeKeyedNonce,
	FRAME_TX_TYPE,
	FrameTransaction,
} from "./index.js";

describe("EIP-8141 FrameTransaction, EIP-8250 Keyed Nonces, EIP-8288 Claims, and Hardfork.BOGOTA", () => {
	it("recognizes Hardfork.BOGOTA and Hegota alias after OSAKA", () => {
		expect(fromString("bogota")).toBe(BOGOTA);
		expect(fromString("Hegota")).toBe(BOGOTA);
		expect(isAtLeast(BOGOTA, OSAKA)).toBe(true);
	});

	it("encodes and decodes EIP-8250 keyed nonces", () => {
		const encoded = encodeKeyedNonce(42n, 7n);
		const decoded = decodeKeyedNonce(encoded);
		expect(decoded).toEqual({ nonceKey: 42n, sequence: 7n });
	});

	it("encodes and decodes 65-byte EIP-8288 claims", () => {
		const claim = {
			scheme: 1,
			dataHash: new Uint8Array(32).fill(0x11),
			vkHash: new Uint8Array(32).fill(0x22),
		};
		const bytes = encodeClaim(claim);
		expect(bytes.length).toBe(Eip8288Claim.BYTES);
		expect(decodeClaim(bytes)).toEqual(claim);
	});

	it("serializes, deserializes, and masks VERIFY calldata in EIP-8141 signing hash", () => {
		const sender = "0x1111111111111111111111111111111111111111" as const;
		const target = "0x2222222222222222222222222222222222222222" as const;
		const claim = {
			scheme: 2,
			dataHash: new Uint8Array(32).fill(0xaa),
			vkHash: new Uint8Array(32).fill(0xbb),
		};

		const txA = FrameTransaction.create({
			chainId: 1n,
			nonceKey: 3n,
			nonce: 9n,
			sender,
			maxPriorityFeePerGas: 1_000_000_000n,
			maxFeePerGas: 20_000_000_000n,
			frames: [
				{
					mode: "verify",
					target: sender,
					gasLimit: 500_000n,
					data: new Uint8Array([1, 2, 3, 4]),
				},
				{
					mode: "sender",
					target,
					gasLimit: 120_000n,
					data: new Uint8Array([0xde, 0xad, 0xbe, 0xef]),
				},
			],
			claims: [claim],
		});

		const secondFrame = txA.frames[1];
		if (!secondFrame) throw new Error("expected second frame");
		const txB = FrameTransaction.create({
			...txA,
			frames: [
				{
					mode: "verify",
					target: sender,
					gasLimit: 500_000n,
					data: new Uint8Array([9, 8, 7, 6, 5]),
				},
				secondFrame,
			],
		});

		// VERIFY calldata must be masked out of signing hash
		expect(FrameTransaction.getSigningHash(txA)).toEqual(
			FrameTransaction.getSigningHash(txB),
		);

		const serialized = FrameTransaction.serialize(txA);
		expect(serialized[0]).toBe(FRAME_TX_TYPE);

		const roundtrip = FrameTransaction.deserialize(serialized);
		expect(roundtrip).toEqual(txA);
	});

	it("matches canonical Guillotine Zig signing hash vector and rejects non-canonical RLP", () => {
		const sender = "0x0000000000000000000000000000000000001111" as const;
		const target = "0x0000000000000000000000000000000000002222" as const;
		const tx = FrameTransaction.create({
			chainId: 1n,
			nonceKey: 7n,
			nonce: 0n,
			sender,
			maxPriorityFeePerGas: 1n,
			maxFeePerGas: 10n,
			frames: [
				{
					mode: "verify",
					target: sender,
					gasLimit: 100_000n,
					data: new TextEncoder().encode("pq-sig-payload"),
				},
				{
					mode: "sender",
					target,
					gasLimit: 100_000n,
					data: new Uint8Array(),
				},
			],
			claims: [
				{
					scheme: 1,
					dataHash: new Uint8Array(32).fill(0xaa),
					vkHash: new Uint8Array(32).fill(0xbb),
				},
			],
		});
		const hashHex = `0x${Array.from(FrameTransaction.getSigningHash(tx))
			.map((b) => b.toString(16).padStart(2, "0"))
			.join("")}`;
		expect(hashHex).toBe(
			"0xd5d92588038a545d09e38fecd70e98a0702672608c4184c2fbac24122d4160c1",
		);

		// Reject non-canonical RLP integer (leading 0x00 byte in chainId field)
		const serialized = FrameTransaction.serialize(tx);
		const bad = new Uint8Array(serialized.length + 1);
		// Replace valid chainId 0x01 with 2-byte non-canonical 0x82 0x00 0x01 via RLP prefix adjustment:
		// Simpler: construct a valid 7-element RLP list with leading-zero integer 0x00 for chainId:
		const nonCanonicalBody = new Uint8Array([
			0xdd, // list of 29 bytes: 1 + 1 + 21 + 1 + 1 + 3 + 1 = 29
			0x00, // NON-CANONICAL integer 0 (should be 0x80)
			0x80, // keyedNonce = 0
			0x94,
			...new Uint8Array(20), // sender
			0x80, // maxPriorityFeePerGas = 0
			0x80, // maxFeePerGas = 0
			0xc2,
			0xc1,
			0x80, // frames placeholder
			0xc0, // empty claims
		]);
		const nonCanonical = new Uint8Array(1 + nonCanonicalBody.length);
		nonCanonical[0] = 0x06;
		nonCanonical.set(nonCanonicalBody, 1);
		expect(() => FrameTransaction.deserialize(nonCanonical)).toThrow(
			/Non-canonical RLP integer/,
		);
		void bad;
	});
});
