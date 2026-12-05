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
	});

	it("enforces EIP-8250 keyed nonce bit-width boundaries", () => {
		const maxKey = (1n << 192n) - 1n;
		const maxSeq = (1n << 64n) - 1n;

		for (const [k, s] of [
			[0n, 0n],
			[0n, maxSeq],
			[maxKey, 0n],
			[maxKey, maxSeq],
			[1n << 128n, 42n],
		] as const) {
			const encoded = encodeKeyedNonce(k, s);
			expect(decodeKeyedNonce(encoded)).toEqual({ nonceKey: k, sequence: s });
		}

		expect(() => encodeKeyedNonce(-1n, 0n)).toThrow(RangeError);
		expect(() => encodeKeyedNonce(1n << 192n, 0n)).toThrow(RangeError);
		expect(() => encodeKeyedNonce(0n, -1n)).toThrow(RangeError);
		expect(() => encodeKeyedNonce(0n, 1n << 64n)).toThrow(RangeError);
		expect(() => decodeKeyedNonce(-1n)).toThrow(RangeError);
		expect(() => decodeKeyedNonce(1n << 256n)).toThrow(RangeError);
	});

	it("validates EIP-8288 claim boundaries", () => {
		const hashA = new Uint8Array(32).fill(0x12);
		const hashB = new Uint8Array(32).fill(0x34);

		for (const scheme of [0, 1, 255]) {
			const encoded = encodeClaim({ scheme, dataHash: hashA, vkHash: hashB });
			expect(decodeClaim(encoded)).toEqual({
				scheme,
				dataHash: hashA,
				vkHash: hashB,
			});
		}

		expect(() =>
			encodeClaim({ scheme: -1, dataHash: hashA, vkHash: hashB }),
		).toThrow(RangeError);
		expect(() =>
			encodeClaim({ scheme: 256, dataHash: hashA, vkHash: hashB }),
		).toThrow(RangeError);
		expect(() =>
			encodeClaim({ scheme: 1.5, dataHash: hashA, vkHash: hashB }),
		).toThrow(RangeError);
		expect(() =>
			encodeClaim({
				scheme: 1,
				dataHash: new Uint8Array(31),
				vkHash: hashB,
			}),
		).toThrow(RangeError);
		expect(() =>
			encodeClaim({
				scheme: 1,
				dataHash: hashA,
				vkHash: new Uint8Array(33),
			}),
		).toThrow(RangeError);
		expect(() => decodeClaim(new Uint8Array(64))).toThrow(RangeError);
		expect(() => decodeClaim(new Uint8Array(66))).toThrow(RangeError);
	});

	it("enforces frame count limits, defensive copying, and DEFAULT/SENDER hash sensitivity", () => {
		const sender = "0xAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" as const;
		const target = "0xBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB" as const;
		const baseFrame = {
			mode: "default" as const,
			target,
			gasLimit: 21_000n,
			data: new Uint8Array([0xaa, 0xbb]),
		};

		// Empty and > MAX_FRAMES rejected
		expect(() =>
			FrameTransaction.create({
				chainId: 1n,
				nonce: 0n,
				sender,
				maxPriorityFeePerGas: 1n,
				maxFeePerGas: 10n,
				frames: [],
			}),
		).toThrow(RangeError);

		expect(() =>
			FrameTransaction.create({
				chainId: 1n,
				nonce: 0n,
				sender,
				maxPriorityFeePerGas: 1n,
				maxFeePerGas: 10n,
				frames: Array.from({ length: FrameTransaction.MAX_FRAMES + 1 }, () => ({
					...baseFrame,
				})),
			}),
		).toThrow(RangeError);

		// Exactly MAX_FRAMES roundtrips cleanly
		const maxTx = FrameTransaction.create({
			chainId: 1n,
			nonce: 0n,
			sender,
			maxPriorityFeePerGas: 1n,
			maxFeePerGas: 10n,
			frames: Array.from({ length: FrameTransaction.MAX_FRAMES }, (_, i) => ({
				mode: i % 3 === 0 ? "default" : i % 3 === 1 ? "verify" : "sender",
				target,
				gasLimit: 25_000n,
				data: new Uint8Array([i]),
			})),
		});
		expect(maxTx.sender).toBe(sender.toLowerCase());
		expect(
			FrameTransaction.deserialize(FrameTransaction.serialize(maxTx)),
		).toEqual(maxTx);

		// Defensive copy: mutating caller buffer must not change tx or signing hash
		const callerData = new Uint8Array([1, 2, 3]);
		const tx1 = FrameTransaction.create({
			chainId: 1n,
			nonce: 0n,
			sender,
			maxPriorityFeePerGas: 1n,
			maxFeePerGas: 10n,
			frames: [
				{ mode: "default", target, gasLimit: 50_000n, data: callerData },
			],
		});
		const hashBefore = FrameTransaction.getSigningHash(tx1);
		callerData[0] = 0xff;
		expect(FrameTransaction.getSigningHash(tx1)).toEqual(hashBefore);

		// DEFAULT frame calldata change MUST alter signing hash (unlike VERIFY)
		const tx2 = FrameTransaction.create({
			chainId: 1n,
			nonce: 0n,
			sender,
			maxPriorityFeePerGas: 1n,
			maxFeePerGas: 10n,
			frames: [
				{
					mode: "default",
					target,
					gasLimit: 50_000n,
					data: new Uint8Array([9, 2, 3]),
				},
			],
		});
		expect(FrameTransaction.getSigningHash(tx2)).not.toEqual(hashBefore);
	});

	it("rejects malformed serialized FrameTransaction payloads", () => {
		const sender = "0x1111111111111111111111111111111111111111" as const;
		const validTx = FrameTransaction.create({
			chainId: 1n,
			nonce: 1n,
			sender,
			maxPriorityFeePerGas: 1n,
			maxFeePerGas: 2n,
			frames: [
				{
					mode: "sender",
					target: sender,
					gasLimit: 50_000n,
					data: new Uint8Array(),
				},
			],
		});
		const validBytes = FrameTransaction.serialize(validTx);

		// Empty or wrong prefix
		expect(() => FrameTransaction.deserialize(new Uint8Array())).toThrow(
			RangeError,
		);
		expect(() => FrameTransaction.deserialize(new Uint8Array([0x06]))).toThrow(
			RangeError,
		);
		const wrongPrefix = new Uint8Array(validBytes);
		wrongPrefix[0] = 0x04;
		expect(() => FrameTransaction.deserialize(wrongPrefix)).toThrow(RangeError);

		// Trailing garbage bytes rejected by canonical RLP decoder
		const withTrailing = new Uint8Array(validBytes.length + 1);
		withTrailing.set(validBytes);
		withTrailing[validBytes.length] = 0x00;
		expect(() => FrameTransaction.deserialize(withTrailing)).toThrow();

		// Invalid sender address on create
		expect(() =>
			FrameTransaction.create({
				chainId: 1n,
				nonce: 0n,
				sender: "0x1234" as `0x${string}`,
				maxPriorityFeePerGas: 1n,
				maxFeePerGas: 2n,
				frames: [
					{
						mode: "default",
						target: sender,
						gasLimit: 50_000n,
						data: new Uint8Array(),
					},
				],
			}),
		).toThrow(RangeError);
	});
});
