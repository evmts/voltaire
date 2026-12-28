import { AbiParameters, Hash, Hex } from "ox";
import {
	AuthorizationTempo as OxAuthorization,
	KeyAuthorization as OxKeyAuthorization,
	SignatureEnvelope as OxSignature,
	TxEnvelopeTempo as OxTx,
} from "ox/tempo";
import { describe, expect, it } from "vitest";
import * as P256 from "../crypto/P256/index.js";
import { Secp256k1 } from "../crypto/Secp256k1/index.js";
import * as SHA256 from "../crypto/SHA256/index.js";
import * as WebAuthnP256 from "../crypto/WebAuthnP256/index.js";
import type { AddressType } from "../primitives/Address/AddressType.js";
import { Address } from "../primitives/Address/index.js";
import type { HashType } from "../primitives/Hash/HashType.js";
import { fromBytes as toHex } from "../primitives/Hex/fromBytes.js";
import { toBytes } from "../primitives/Hex/toBytes.js";
import type { PrivateKeyType } from "../primitives/PrivateKey/PrivateKeyType.js";
import * as Rlp from "../primitives/Rlp/index.js";
import {
	AuthorizationTempo,
	KeyAuthorization,
	SignatureEnvelope,
	TokenId,
	TxEnvelopeTempo,
} from "./index.js";

type Random = (max: number) => number;

/** Drop the `Address` and `Hash` prototypes, which vitest compares. */
const plain = <T>(value: T): T => structuredClone(value);

/** Repeatable pseudo-random numbers (mulberry32). */
function seeded(seed: number): Random {
	let state = seed;
	return (max) => {
		state = (state + 0x6d2b79f5) | 0;
		let t = Math.imul(state ^ (state >>> 15), 1 | state);
		t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
		return ((t ^ (t >>> 14)) >>> 0) % max;
	};
}

const bytes = (random: Random, size: number) =>
	Uint8Array.from({ length: size }, () => random(256));
const address = (random: Random) => bytes(random, 20) as AddressType;
const hash = (random: Random) => bytes(random, 32) as HashType;
const uint = (random: Random, size: number) =>
	BigInt(`0x0${toHex(bytes(random, random(size + 1))).slice(2)}`);
const list = <T>(random: Random, max: number, item: () => T) =>
	Array.from({ length: random(max + 1) }, item);
const maybe = <T extends object>(random: Random, value: () => T) =>
	random(2) === 0 ? value() : undefined;

function primitive(random: Random): SignatureEnvelope.PrimitiveEnvelope {
	const signature = { r: hash(random), s: hash(random) };
	const publicKey = bytes(random, 64);
	switch (random(3)) {
		case 0:
			return {
				type: "secp256k1",
				signature: { ...signature, v: 27 + random(2) },
			};
		case 1:
			return { type: "p256", prehash: random(2) === 1, publicKey, signature };
		default:
			return {
				type: "webAuthn",
				metadata: {
					authenticatorData: toHex(bytes(random, 37)) as `0x${string}`,
					clientDataJSON: JSON.stringify({ challenge: "é}{", n: random(99) }),
				},
				publicKey,
				signature,
			};
	}
}

function anySignature(random: Random): SignatureEnvelope.SignatureEnvelopeType {
	if (random(3) > 0) return primitive(random);
	return {
		type: "keychain",
		inner: primitive(random),
		userAddress: address(random),
		version: random(2) === 0 ? "v1" : "v2",
	};
}

function keyAuthorization(
	random: Random,
): KeyAuthorization.SignedKeyAuthorization {
	const targets = list(random, 3, () => address(random));
	return KeyAuthorization.from({
		...maybe(random, () => ({ account: address(random) })),
		address: address(random),
		...maybe(random, () => ({
			allowedCalls: targets.map((target) => ({
				target,
				...maybe(random, () => ({
					selectorRules: [
						{ selector: bytes(random, 4) },
						{ recipients: [address(random)], selector: bytes(random, 4) },
					],
				})),
			})),
		})),
		chainId: uint(random, 6),
		...maybe(random, () => ({ expiry: 1n + uint(random, 6) })),
		isAdmin: random(2) === 0,
		...maybe(random, () => ({
			limits: list(random, 2, () => ({
				limit: uint(random, 32),
				token: address(random),
				...maybe(random, () => ({ period: 1n + uint(random, 6) })),
			})),
		})),
		signature: primitive(random),
		type: primitive(random).type,
		...maybe(random, () => ({ witness: hash(random) })),
	}) as KeyAuthorization.SignedKeyAuthorization;
}

function transaction(random: Random): TxEnvelopeTempo.TxEnvelopeTempoType {
	const authorizationList = list(random, 2, () => ({
		address: address(random),
		chainId: uint(random, 6),
		nonce: uint(random, 8),
		signature: anySignature(random),
	}));
	const tip = uint(random, 15);
	const validAfter = 1n + uint(random, 5);
	const feePayer = random(3);
	return TxEnvelopeTempo.from({
		accessList: list(random, 2, () => ({
			address: address(random),
			storageKeys: list(random, 2, () => hash(random)),
		})),
		authorizationList,
		calls: [
			{
				data: bytes(random, random(80)),
				value: uint(random, 32),
				...(authorizationList.length > 0 || random(2) === 0
					? { to: address(random) }
					: {}),
			},
			...list(random, 3, () => ({
				data: bytes(random, random(3)),
				to: address(random),
				value: uint(random, 2),
			})),
		],
		chainId: 1n + uint(random, 6),
		...(feePayer === 1 && { feePayerSignature: null }),
		...(feePayer === 2 && {
			// Leading zeros, which RLP drops.
			feePayerSignature: {
				r: hash(random).fill(0, 0, random(4)) as HashType,
				s: hash(random),
				v: 27 + random(2),
			},
		}),
		...maybe(random, () => ({ feeToken: address(random) })),
		gasLimit: uint(random, 8),
		...maybe(random, () => ({ keyAuthorization: keyAuthorization(random) })),
		maxFeePerGas: tip + uint(random, 15),
		maxPriorityFeePerGas: tip,
		nonce: uint(random, 8),
		nonceKey: uint(random, 32),
		...maybe(random, () => ({ signature: anySignature(random) })),
		...maybe(random, () => ({ validAfter })),
		...maybe(random, () => ({ validBefore: validAfter + 1n })),
	});
}

// ox/tempo is the reference TypeScript implementation. It uses hex strings.
function signatureToOx(
	envelope: SignatureEnvelope.SignatureEnvelopeType,
): OxSignature.SignatureEnvelope {
	if (envelope.type === "keychain") {
		return {
			type: "keychain",
			inner: signatureToOx(envelope.inner),
			userAddress: toHex(envelope.userAddress),
			version: envelope.version,
		} as OxSignature.SignatureEnvelope;
	}
	const { signature } = envelope;
	const scalars = { r: toHex(signature.r), s: toHex(signature.s) };
	if (envelope.type === "secp256k1") {
		return {
			type: "secp256k1",
			signature: { ...scalars, yParity: envelope.signature.v - 27 },
		} as OxSignature.SignatureEnvelope;
	}
	const { publicKey } = envelope;
	return {
		...envelope,
		publicKey: {
			prefix: 4,
			x: toHex(publicKey.slice(0, 32)),
			y: toHex(publicKey.slice(32)),
		},
		signature: scalars,
	} as OxSignature.SignatureEnvelope;
}

function keyAuthorizationToOx(
	value: KeyAuthorization.KeyAuthorizationType,
): OxKeyAuthorization.KeyAuthorization {
	return {
		...(value.account && { account: toHex(value.account) }),
		address: toHex(value.address),
		chainId: value.chainId,
		...(value.expiry && { expiry: Number(value.expiry) }),
		...(value.isAdmin && { isAdmin: true }),
		...(value.limits && {
			limits: value.limits.map(({ limit, period, token }) => ({
				limit,
				token: toHex(token),
				...(period && { period: Number(period) }),
			})),
		}),
		...(value.allowedCalls && {
			scopes: value.allowedCalls.flatMap(({ selectorRules, target }) =>
				(selectorRules ?? [undefined]).map((rule) => ({
					address: toHex(target),
					...(rule && { selector: toHex(rule.selector) }),
					...(rule?.recipients && { recipients: rule.recipients.map(toHex) }),
				})),
			),
		}),
		...(value.signature && { signature: signatureToOx(value.signature) }),
		type: value.type,
		...(value.witness && { witness: toHex(value.witness) }),
	} as OxKeyAuthorization.KeyAuthorization;
}

function transactionToOx(
	tx: TxEnvelopeTempo.TxEnvelopeTempoType,
): OxTx.TxEnvelopeTempo {
	const { feePayerSignature: feePayer } = tx;
	return {
		type: "tempo",
		accessList: tx.accessList.map((item) => ({
			address: toHex(item.address),
			storageKeys: item.storageKeys.map(toHex),
		})),
		authorizationList: tx.authorizationList.map((item) => ({
			address: toHex(item.address),
			chainId: Number(item.chainId),
			nonce: item.nonce,
			signature: signatureToOx(item.signature),
		})),
		calls: tx.calls.map(({ data, to, value }) => ({
			value,
			...(data && { data: toHex(data) }),
			...(to && { to: toHex(to) }),
		})),
		chainId: Number(tx.chainId),
		...(feePayer === null && { feePayerSignature: null }),
		...(feePayer && {
			feePayerSignature: {
				r: toHex(feePayer.r),
				s: toHex(feePayer.s),
				yParity: feePayer.v - 27,
			},
		}),
		...(tx.feeToken && { feeToken: toHex(tx.feeToken) }),
		gas: tx.gasLimit,
		...(tx.keyAuthorization && {
			keyAuthorization: keyAuthorizationToOx(tx.keyAuthorization),
		}),
		maxFeePerGas: tx.maxFeePerGas,
		maxPriorityFeePerGas: tx.maxPriorityFeePerGas,
		nonce: tx.nonce,
		nonceKey: tx.nonceKey,
		...(tx.signature && { signature: signatureToOx(tx.signature) }),
		...(tx.validAfter && { validAfter: Number(tx.validAfter) }),
		...(tx.validBefore && { validBefore: Number(tx.validBefore) }),
	} as OxTx.TxEnvelopeTempo;
}

const random = seeded(318);
const transactions = Array.from({ length: 400 }, () => transaction(random));
const recipient = toBytes(
	"0x742d35cc6634c0532925a3b844bc9e7595f251e3",
) as AddressType;
const base = { calls: [{ to: recipient }], chainId: 4217n } as const;
const privateKey = toBytes(`0x${"11".repeat(32)}`) as PrivateKeyType;
const sender = SignatureEnvelope.extractAddress({
	payload: TxEnvelopeTempo.getSignPayload(base),
	signature: SignatureEnvelope.from(
		Secp256k1.signHash(TxEnvelopeTempo.getSignPayload(base), privateKey),
	),
});

describe("against ox/tempo", () => {
	it("encodes and hashes 400 random transactions identically", () => {
		for (const tx of transactions) {
			const ox = transactionToOx(tx);
			expect(toHex(TxEnvelopeTempo.serialize(tx))).toBe(OxTx.serialize(ox));
			expect(toHex(TxEnvelopeTempo.getSignPayload(tx))).toBe(
				OxTx.getSignPayload(ox),
			);
			expect(toHex(TxEnvelopeTempo.getSignPayload(tx, { from: sender }))).toBe(
				OxTx.getSignPayload(ox, { from: toHex(sender) as `0x${string}` }),
			);
			expect(
				toHex(TxEnvelopeTempo.getFeePayerSignPayload(tx, { sender })),
			).toBe(
				OxTx.getFeePayerSignPayload(ox, {
					sender: toHex(sender) as `0x${string}`,
				}),
			);
			if (tx.signature && tx.feePayerSignature !== null) {
				expect(toHex(TxEnvelopeTempo.hash(tx))).toBe(
					OxTx.hash(ox as OxTx.TxEnvelopeTempo<true>),
				);
			}
		}
	});

	it("reads back what it wrote", () => {
		for (const tx of transactions) {
			const { feeToken, ...rest } = tx;
			expect(
				TxEnvelopeTempo.deserialize(TxEnvelopeTempo.serialize(tx)),
			).toEqual(tx.feePayerSignature === null ? rest : tx);
			// A random secp256k1 signature has no known signer, so drop it.
			const { feePayerSignature: _, signature, ...unsigned } = tx;
			const isKnown = signature && signature.type !== "secp256k1";
			const request = isKnown ? { ...unsigned, signature } : unsigned;
			const from = isKnown ? TxEnvelopeTempo.getSender(tx) : sender;
			expect(
				TxEnvelopeTempo.deserialize(
					TxEnvelopeTempo.serialize(request, {
						format: "feePayer",
						sender: from,
					}),
				),
			).toEqual({ ...request, feePayerSignature: null, from: plain(from) });
		}
	});

	it("encodes and hashes access keys and authorizations identically", () => {
		for (let i = 0; i < 200; i++) {
			const key = keyAuthorization(random);
			const ox = keyAuthorizationToOx(key);
			const encoded = KeyAuthorization.serialize(key);
			expect(toHex(encoded)).toBe(OxKeyAuthorization.serialize(ox));
			expect(toHex(KeyAuthorization.getSignPayload(key))).toBe(
				OxKeyAuthorization.getSignPayload(ox),
			);
			expect(KeyAuthorization.deserialize(encoded)).toEqual(key);

			const authorization = {
				address: address(random),
				chainId: uint(random, 6),
				nonce: uint(random, 8),
			};
			expect(toHex(AuthorizationTempo.getSignPayload(authorization))).toBe(
				OxAuthorization.getSignPayload({
					...authorization,
					address: toHex(authorization.address) as `0x${string}`,
					chainId: Number(authorization.chainId),
				}),
			);
		}
	});
});

describe("signing", () => {
	it("recovers a secp256k1 sender", () => {
		const signature = Secp256k1.signHash(
			TxEnvelopeTempo.getSignPayload(base),
			privateKey,
		);
		const signed = TxEnvelopeTempo.from(base, { signature });
		expect(TxEnvelopeTempo.getSender(signed)).toEqual(sender);
		expect(
			TxEnvelopeTempo.from(TxEnvelopeTempo.serialize(signed)),
		).toStrictEqual({
			...plain(signed),
			calls: [{ data: new Uint8Array(0), to: recipient, value: 0n }],
		});
	});

	it("carries a P256 signature that verifies", () => {
		const payload = TxEnvelopeTempo.getSignPayload(base);
		const publicKey = P256.derivePublicKey(privateKey);
		const signed = TxEnvelopeTempo.from(base, {
			signature: { publicKey, signature: P256.sign(payload, privateKey) },
		});
		const read = TxEnvelopeTempo.deserialize(TxEnvelopeTempo.serialize(signed));
		if (read.signature?.type !== "p256") throw new Error("not p256");
		expect(
			P256.verify(
				read.signature.signature,
				TxEnvelopeTempo.getSignPayload(read),
				read.signature.publicKey,
			),
		).toBe(true);
	});

	it("carries a passkey signature that verifies", () => {
		const challenge = TxEnvelopeTempo.getSignPayload(base);
		const { metadata, payload } = WebAuthnP256.getSignPayload({
			challenge,
			origin: "https://example.com",
			rpId: "example.com",
		});
		const publicKey = P256.derivePublicKey(privateKey);
		const signature = P256.sign(SHA256.hash(payload), privateKey);
		const signed = TxEnvelopeTempo.from(base, {
			signature: { metadata, publicKey, signature },
		});
		const read = TxEnvelopeTempo.deserialize(TxEnvelopeTempo.serialize(signed));
		if (read.signature?.type !== "webAuthn") throw new Error("not webAuthn");
		expect(
			WebAuthnP256.verify({
				...read.signature,
				challenge: TxEnvelopeTempo.getSignPayload(read),
				metadata: { ...metadata, ...read.signature.metadata },
			}),
		).toBe(true);
	});

	it("binds an access key signature to its account", () => {
		const account = recipient;
		const signature = SignatureEnvelope.from({
			inner: {
				signature: Secp256k1.signHash(
					TxEnvelopeTempo.getSignPayload(base, { from: account }),
					privateKey,
				),
				type: "secp256k1",
			},
			userAddress: account,
		});
		const signed = TxEnvelopeTempo.from(base, { signature });
		const payload = TxEnvelopeTempo.getSignPayload(signed);
		expect(TxEnvelopeTempo.getSender(signed)).toEqual(account);
		expect(SignatureEnvelope.extractAddress({ payload, signature })).toEqual(
			sender,
		);
	});

	it("lets a fee payer sign after the sender", () => {
		const request = { ...base, feePayerSignature: null };
		const signed = TxEnvelopeTempo.from(request, {
			signature: Secp256k1.signHash(
				TxEnvelopeTempo.getSignPayload(request),
				privateKey,
			),
		});
		expect(() => TxEnvelopeTempo.hash(signed)).toThrow("fee payer has not");
		const sponsored = TxEnvelopeTempo.from({
			...signed,
			feeToken: TokenId.toAddress(1n),
		});
		const payload = TxEnvelopeTempo.getFeePayerSignPayload(sponsored);
		const final = TxEnvelopeTempo.from(sponsored, {
			feePayerSignature: Secp256k1.signHash(payload, privateKey),
		});
		expect(TxEnvelopeTempo.getSender(final)).toEqual(sender);
		expect(TxEnvelopeTempo.getFeePayerSignPayload(final)).toEqual(payload);
		expect(TxEnvelopeTempo.hash(final)).toHaveLength(32);
	});

	it("rejects a fee payer request that names another sender", () => {
		const request = { ...base, feePayerSignature: null };
		const payload = TxEnvelopeTempo.getSignPayload(request);
		const signed = TxEnvelopeTempo.from(request, {
			signature: Secp256k1.signHash(payload, privateKey),
		});
		const honest = TxEnvelopeTempo.serialize(signed, { format: "feePayer" });
		expect(TxEnvelopeTempo.deserialize(honest).from).toEqual(plain(sender));

		const forged = TxEnvelopeTempo.serialize(signed, {
			format: "feePayer",
			sender: recipient,
		});
		expect(() => TxEnvelopeTempo.deserialize(forged)).toThrow(
			"sender did not make the signature",
		);
	});

	it("needs a sender and its signature", () => {
		expect(() => TxEnvelopeTempo.hash(base)).toThrow("sender has not signed");
		expect(() => TxEnvelopeTempo.getFeePayerSignPayload(base)).toThrow(
			"sender of this transaction is unknown",
		);
	});
});

describe("rules that Tempo nodes enforce", () => {
	const signature = primitive(seeded(1));
	it.each([
		["no calls", { calls: [] }, "calls cannot be empty"],
		["chain zero", { chainId: 0n }, "chainId"],
		["a numeric chain", { chainId: 1 }, "chainId"],
		["a tip above the fee cap", { maxPriorityFeePerGas: 1n }, "exceeds"],
		["a fee above 128 bits", { maxFeePerGas: 1n << 128n }, "maxFeePerGas"],
		["a nonce above 64 bits", { nonce: 1n << 64n }, "nonce"],
		["a validBefore of zero", { validBefore: 0n }, "validBefore"],
		["an empty window", { validAfter: 5n, validBefore: 5n }, "later than"],
		["a short fee token", { feeToken: new Uint8Array(19) }, "feeToken"],
		["hex data", { calls: [{ data: "0x", to: recipient }] }, "data"],
		[
			"contract creation after the first call",
			{ calls: [{ to: recipient }, {}] },
			"Only the first call",
		],
		[
			"contract creation with a delegation",
			{
				authorizationList: [
					{ address: recipient, chainId: 1n, nonce: 0n, signature },
				],
				calls: [{}],
			},
			"cannot create a contract",
		],
		[
			"an unsigned access key",
			{ keyAuthorization: { address: recipient, chainId: 1n, type: "p256" } },
			"keyAuthorization needs a signature",
		],
	])("rejects %s", (_, fields, message) => {
		const tx = { ...base, ...fields } as never;
		expect(() => TxEnvelopeTempo.from(tx)).toThrow(message);
		expect(TxEnvelopeTempo.validate(tx)).toBe(false);
	});

	it("accepts the smallest transaction", () => {
		expect(TxEnvelopeTempo.validate(base)).toBe(true);
	});
});

describe("malformed encodings", () => {
	const fields = () =>
		(
			Rlp.decode(TxEnvelopeTempo.serialize(base).slice(1)).data as {
				value: Rlp.BrandedRlp[];
			}
		).value;
	const encode = (items: unknown[], type = 0x76) =>
		Uint8Array.of(type, ...Rlp.encode(items as Rlp.Encodable));
	const replace = (index: number, value: unknown) => {
		const items: unknown[] = fields();
		items[index] = value;
		return encode(items);
	};
	const empty = new Uint8Array(0);
	it.each([
		["another type", () => encode(fields(), 0x02), "unknown type byte"],
		["12 fields", () => encode(fields().slice(0, 12)), "expected 13 fields"],
		[
			"16 fields",
			() => encode([...fields(), [], empty, empty]),
			"expected 15 fields",
		],
		["a list as a nonce", () => replace(7, []), "nonce"],
		["a padded integer", () => replace(0, Uint8Array.of(0, 1)), "leading zero"],
		["a 9-byte chain", () => replace(0, new Uint8Array(9).fill(1)), "chainId"],
		["a one-byte fee payer", () => replace(11, Uint8Array.of(1)), "not a list"],
		[
			"a 4-field call",
			() => replace(4, [[recipient, empty, empty, empty]]),
			"3 fields",
		],
		[
			"an unsupported signature",
			() => encode([...fields(), Uint8Array.of(0x05, 1)]),
			"unsupported type 5",
		],
	])("rejects %s", (_, input, message) => {
		expect(() => TxEnvelopeTempo.deserialize(input())).toThrow(message);
	});

	it("rejects every truncation", () => {
		const encoded = TxEnvelopeTempo.serialize(
			transactions.find((tx) => tx.keyAuthorization && tx.signature) as never,
		);
		for (let size = 0; size < encoded.length; size++) {
			expect(() =>
				TxEnvelopeTempo.deserialize(encoded.slice(0, size)),
			).toThrow();
		}
	});

	it("never reads a changed transaction as something it would hash differently", () => {
		const flip = seeded(76);
		for (const tx of transactions.slice(0, 200)) {
			const encoded = TxEnvelopeTempo.serialize(tx);
			for (let i = 0; i < 20; i++) {
				const changed = encoded.slice();
				changed[1 + flip(changed.length - 1)] = flip(256);
				let read: TxEnvelopeTempo.TxEnvelopeTempoType;
				try {
					read = TxEnvelopeTempo.deserialize(changed);
				} catch (error) {
					expect(error).toHaveProperty("code");
					continue;
				}
				expect(TxEnvelopeTempo.serialize(read)).toEqual(changed);
			}
		}
	});

	it("rejects a key authorization with a trailing empty field", () => {
		const key = [Uint8Array.of(1), empty, recipient];
		expect(KeyAuthorization.deserialize(Rlp.encode([key]))).toEqual({
			address: recipient,
			chainId: 1n,
			type: "secp256k1",
		});
		expect(() =>
			KeyAuthorization.deserialize(Rlp.encode([[...key, empty]])),
		).toThrow("not canonical");
	});
});

describe("SignatureEnvelope", () => {
	const signature = Secp256k1.signHash(
		TxEnvelopeTempo.getSignPayload(base),
		privateKey,
	);

	it("reads a recovery value of 0 or 1 and writes 27 or 28", () => {
		const encoded = SignatureEnvelope.serialize({
			type: "secp256k1",
			signature,
		});
		expect(encoded[64]).toBe(signature.v);
		encoded[64] = signature.v - 27;
		expect(SignatureEnvelope.deserialize(encoded)).toEqual(
			plain(SignatureEnvelope.from(signature)),
		);
		encoded[64] = 29;
		expect(() => SignatureEnvelope.deserialize(encoded)).toThrow("v 29");
	});

	it("normalizes a recovery value of 0 or 1", () => {
		const parity = { ...signature, v: signature.v - 27 };
		const expected = SignatureEnvelope.from(signature);
		expect(SignatureEnvelope.from(parity)).toEqual(expected);
		expect(
			SignatureEnvelope.from({ type: "secp256k1", signature: parity }),
		).toEqual(expected);
	});

	it.each([undefined, "\ud800"])("rejects client data %j", (clientDataJSON) => {
		expect(() =>
			SignatureEnvelope.from({
				metadata: {
					authenticatorData: `0x${"00".repeat(37)}`,
					clientDataJSON: clientDataJSON as string,
				},
				publicKey: new Uint8Array(64),
				signature,
			}),
		).toThrow("clientDataJSON");
	});

	it("rejects a short account for an access key", () => {
		expect(() =>
			TxEnvelopeTempo.getSignPayload(base, {
				from: new Uint8Array(19) as AddressType,
			}),
		).toThrow("userAddress");
	});

	it("matches ox/tempo for every type", () => {
		for (let i = 0; i < 200; i++) {
			const envelope = anySignature(random);
			const encoded = SignatureEnvelope.serialize(envelope);
			expect(toHex(encoded)).toBe(
				OxSignature.serialize(signatureToOx(envelope)),
			);
			expect(SignatureEnvelope.deserialize(encoded)).toEqual(envelope);
		}
	});

	it("rejects an access key that signs for an access key", () => {
		const inner = { signature, type: "secp256k1" } as const;
		const keychain = SignatureEnvelope.from({ inner, userAddress: recipient });
		expect(() =>
			SignatureEnvelope.from({
				inner: keychain as never,
				userAddress: recipient,
			}),
		).toThrow("inner signature");
		const encoded = SignatureEnvelope.serialize(keychain);
		expect(() =>
			SignatureEnvelope.deserialize(
				Uint8Array.of(0x04, ...recipient, ...encoded),
			),
		).toThrow("unsupported type 4");
	});

	it("rejects authenticator data with extensions, which Tempo does not accept", () => {
		expect(() =>
			SignatureEnvelope.from({
				metadata: {
					authenticatorData: `0x${"00".repeat(38)}`,
					clientDataJSON: "{}",
				},
				publicKey: new Uint8Array(64),
				signature,
			}),
		).toThrow("authenticatorData");
	});
});

describe("KeyAuthorization", () => {
	const key = { address: recipient, chainId: 1n, type: "p256" } as const;
	it.each([
		["an expiry of zero", { expiry: 0n }, "expiry"],
		["an unknown key type", { type: "ed25519" }, "type"],
		["a short witness", { witness: new Uint8Array(31) }, "witness"],
		[
			"a limit period of zero",
			{ limits: [{ limit: 1n, period: 0n, token: recipient }] },
			"period",
		],
		[
			"an empty selector list",
			{ allowedCalls: [{ selectorRules: [], target: recipient }] },
			"allows everything",
		],
		[
			"an empty recipient list",
			{
				allowedCalls: [
					{
						selectorRules: [{ recipients: [], selector: new Uint8Array(4) }],
						target: recipient,
					},
				],
			},
			"allows everything",
		],
	])("rejects %s", (_, fields, message) => {
		expect(() => KeyAuthorization.from({ ...key, ...fields } as never)).toThrow(
			message,
		);
	});

	it("keeps an empty limit list, which allows no spending", () => {
		const none = KeyAuthorization.from({ ...key, limits: [] });
		expect(
			KeyAuthorization.deserialize(KeyAuthorization.serialize(none)),
		).toEqual(none);
		expect(KeyAuthorization.getSignPayload(none)).not.toEqual(
			KeyAuthorization.getSignPayload(key),
		);
	});
});

describe("TokenId", () => {
	it("converts between IDs and addresses", () => {
		const token = Address("0x20c0000000000000000000000000000000000001");
		expect(toHex(TokenId.toAddress(1n))).toBe(toHex(token));
		expect(TokenId.from(token)).toBe(1n);
		const max = (1n << 144n) - 1n;
		expect(TokenId.fromAddress(TokenId.toAddress(max))).toBe(max);
		expect(() => TokenId.from(max + 1n)).toThrow("out of range");
		expect(() => TokenId.fromAddress(recipient)).toThrow("not a TIP-20");
	});

	it("computes the ID of a new token", () => {
		const salt = `0x${"00".repeat(31)}01` as const;
		const creator = "0x1234567890123456789012345678901234567890";
		// abi.encode(sender, salt), as the TIP-20 factory hashes it
		const encoded = AbiParameters.encode(
			AbiParameters.from("address, bytes32"),
			[creator, salt],
		);
		expect(
			TokenId.compute({ salt: toBytes(salt), sender: Address(creator) }),
		).toBe(Hex.toBigInt(Hex.slice(Hash.keccak256(encoded), 0, 8)));
	});
});
