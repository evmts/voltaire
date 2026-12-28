import { WebAuthnP256 as OxWebAuthnP256 } from "ox";
import { afterEach, describe, expect, it, vi } from "vitest";
import { Base64 } from "../../primitives/Base64/index.js";
import * as Hex from "../../primitives/Hex/index.js";
import { Keccak256 } from "../Keccak256/index.js";
import { CURVE_ORDER, P256 } from "../P256/index.js";
import { SHA256 } from "../SHA256/index.js";
import * as WebCryptoP256 from "../WebCryptoP256/index.js";
import { decodeCbor } from "./decodeCbor.js";
import * as WebAuthnP256 from "./index.js";

/**
 * ES256 vectors from WebAuthn Level 3, sections 16.2 and 16.3.
 *
 * @see https://www.w3.org/TR/webauthn-3/#sctn-test-vectors
 */

/** Section 16.2: no attestation. The assertion has the user-verified flag clear. */
const noAttestation = {
	credentialId:
		"0xf91f391db4c9b2fde0ea70189cba3fb63f579ba6122b33ad94ff3ec330084be4",
	privateKey:
		"0x6e68e7a58484a3264f66b77f5d6dc5bc36a47085b615c9727ab334e8c369c2ee",
	attestationObject:
		"0xa363666d74646e6f6e656761747453746d74a068617574684461746158a4bfabc37432958b063360d3ad6461c9c4735ae7f8edd46592a5e0f01452b2e4b559000000008446ccb9ab1db374750b2367ff6f3a1f0020f91f391db4c9b2fde0ea70189cba3fb63f579ba6122b33ad94ff3ec330084be4a5010203262001215820afefa16f97ca9b2d23eb86ccb64098d20db90856062eb249c33a9b672f26df61225820930a56b87a2fca66334b03458abf879717c12cc68ed73290af2e2664796b9220",
	challenge:
		"0x39c0e7521417ba54d43e8dc95174f423dee9bf3cd804ff6d65c857c9abf4d408",
	authenticatorData:
		"0xbfabc37432958b063360d3ad6461c9c4735ae7f8edd46592a5e0f01452b2e4b51900000000",
	clientDataJSON:
		"0x7b2274797065223a22776562617574686e2e676574222c226368616c6c656e6765223a224f63446e55685158756c5455506f334a5558543049393770767a7a59425039745a63685879617630314167222c226f726967696e223a2268747470733a2f2f6578616d706c652e6f7267222c2263726f73734f726967696e223a66616c73657d",
	signature:
		"0x3046022100f50a4e2e4409249c4a853ba361282f09841df4dd4547a13a87780218deffcd380221008480ac0f0b93538174f575bf11a1dd5d78c6e486013f937295ea13653e331e87",
} as const;

/** Section 16.3: packed self attestation. */
const selfAttestation = {
	credentialId:
		"0x455ef34e2043a87db3d4afeb39bbcb6cc32df9347c789a865ecdca129cbef58c",
	privateKey:
		"0xb4bbfa5d68e1693b6ef5a19a0e60ef7ee2cbcac81f7fec7006ac3a21e0c5116a",
	attestationObject:
		"0xa363666d74667061636b65646761747453746d74a263616c672663736967584630440220067a20754ab925005dbf378097c92120031581c73228d1fb4f5b881bcd7da98302207fc7b147558c7c0eba3af18bd9d121fa3d3a26d17fe3f220272178f473b6006d68617574684461746158a4bfabc37432958b063360d3ad6461c9c4735ae7f8edd46592a5e0f01452b2e4b55d00000000df850e09db6afbdfab51697791506cfc0020455ef34e2043a87db3d4afeb39bbcb6cc32df9347c789a865ecdca129cbef58ca5010203262001215820eb151c8176b225cc651559fecf07af450fd85802046656b34c18f6cf193843c5225820927b8aa427a2be1b8834d233a2d34f61f13bfd44119c325d5896e183fee484f2",
	challenge:
		"0x4478a10b1352348dd160c1353b0d469b5db19eb91c27f7dfa6fed39fe26af20b",
	authenticatorData:
		"0xbfabc37432958b063360d3ad6461c9c4735ae7f8edd46592a5e0f01452b2e4b50900000000",
	clientDataJSON:
		"0x7b2274797065223a22776562617574686e2e676574222c226368616c6c656e6765223a225248696843784e534e493352594d45314f7731476d3132786e726b634a5f6666707637546e2d4a71386773222c226f726967696e223a2268747470733a2f2f6578616d706c652e6f7267222c2263726f73734f726967696e223a66616c73652c22657874726144617461223a22636c69656e74446174614a534f4e206d617920626520657874656e6465642077697468206164646974696f6e616c206669656c647320696e20746865206675747572652c207375636820617320746869733a206754623533727a36456853576f6d58477a696d433151227d",
	signature:
		"0x304402203310b9431903c401f1be2bdc8d23a4007682dbbddcf846994947b7f465daf84002204e94dd00047b316061b3b99772b7efd95994a83ef584b3b6b825ea3550251b66",
} as const;

const rpId = "example.org";
const origin = "https://example.org";
const challenge = "0xdeadbeef";
const buffer = (hex: string) => Hex.toBytes(hex).buffer as ArrayBuffer;
const base64Url = (hex: string) =>
	Buffer.from(Hex.toBytes(hex)).toString("base64url");

/** Credential shaped like the one a browser returns for a W3C vector. */
function registration(attestationObject: string, id = "id") {
	return { id, response: { attestationObject: buffer(attestationObject) } };
}
function assertion(vector: typeof noAttestation | typeof selfAttestation) {
	return {
		id: base64Url(vector.credentialId),
		response: {
			authenticatorData: buffer(vector.authenticatorData),
			clientDataJSON: buffer(vector.clientDataJSON),
			signature: buffer(vector.signature),
		},
	};
}

/** Signs like an authenticator, with a key the test holds. */
function softSign(
	options: Partial<Parameters<typeof WebAuthnP256.getSignPayload>[0]> = {},
) {
	const privateKey = P256.randomPrivateKey();
	const { metadata, payload } = WebAuthnP256.getSignPayload({
		challenge,
		origin,
		rpId,
		...options,
	});
	return {
		challenge: challenge as `0x${string}`,
		metadata,
		publicKey: P256.derivePublicKey(privateKey),
		signature: P256.sign(SHA256.hash(payload), privateKey),
		privateKey,
	};
}

/** Re-signs modified authenticator data, so only the check under test fails. */
function withAuthenticatorData(edit: (data: Uint8Array) => Uint8Array) {
	const signed = softSign();
	const data = edit(Hex.toBytes(signed.metadata.authenticatorData));
	const payload = new Uint8Array([
		...data,
		...SHA256.hash(new TextEncoder().encode(signed.metadata.clientDataJSON)),
	]);
	return {
		...signed,
		metadata: { ...signed.metadata, authenticatorData: Hex.fromBytes(data) },
		signature: P256.sign(SHA256.hash(payload), signed.privateKey),
	};
}

/** Re-signs modified client data, so only the check under test fails. */
function withClientData(edit: (json: string) => string) {
	const signed = softSign();
	const { authenticatorData } = signed.metadata;
	const clientDataJSON = edit(signed.metadata.clientDataJSON);
	const payload = new Uint8Array([
		...Hex.toBytes(authenticatorData),
		...SHA256.hash(new TextEncoder().encode(clientDataJSON)),
	]);
	return {
		...signed,
		metadata: { ...signed.metadata, clientDataJSON },
		signature: P256.sign(SHA256.hash(payload), signed.privateKey),
	};
}
const setFlags = (flags: number, tail: number[] = []) =>
	withAuthenticatorData((data) => {
		data[32] = flags;
		return new Uint8Array([...data, ...tail]);
	});

afterEach(() => vi.unstubAllGlobals());

describe("W3C WebAuthn Level 3 vectors", () => {
	it.each([
		["no attestation", noAttestation],
		["self attestation", selfAttestation],
	])("registers and verifies: %s", async (_, vector) => {
		const credential = await WebAuthnP256.createCredential({
			createFn: async () =>
				registration(vector.attestationObject, "credential") as never,
			rp: { id: rpId, name: "Example" },
			user: { name: "alice" },
		});
		expect(credential.id).toBe("credential");
		expect(credential.publicKey).toEqual(
			P256.derivePublicKey(Hex.toBytes(vector.privateKey)),
		);

		const signed = await WebAuthnP256.sign({
			challenge: vector.challenge,
			credentialId: base64Url(vector.credentialId),
			getFn: async () => assertion(vector) as never,
			rpId,
		});
		expect(signed.id).toBe(base64Url(vector.credentialId));
		const options = {
			challenge: vector.challenge,
			metadata: signed.metadata,
			origin,
			publicKey: credential.publicKey,
			rpId,
			signature: signed.signature,
			// Neither vector sets the user-verified flag.
			userVerification: "preferred",
		} as const;
		expect(WebAuthnP256.verify(options)).toBe(true);
		expect(
			WebAuthnP256.verify({ ...options, userVerification: "required" }),
		).toBe(false);
		expect(WebAuthnP256.verify({ ...options, rpId: "evil.org" })).toBe(false);
	});
});

describe("createCredential", () => {
	const options = { rp: { id: rpId, name: "Example" }, user: { name: "a" } };

	it("asks the browser for an ES256 credential", async () => {
		const create = vi.fn(async () =>
			registration(noAttestation.attestationObject),
		);
		vi.stubGlobal("navigator", { credentials: { create } });
		await WebAuthnP256.createCredential(options);
		expect(create).toHaveBeenCalledWith({
			publicKey: expect.objectContaining({
				pubKeyCredParams: [{ type: "public-key", alg: -7 }],
				rp: options.rp,
			}),
		});
	});

	it("keeps the platform error as the cause", async () => {
		const denied = new DOMException("Dismissed", "NotAllowedError");
		await expect(
			WebAuthnP256.createCredential({
				...options,
				createFn: () => Promise.reject(denied),
			}),
		).rejects.toMatchObject({ name: "CreateCredentialError", cause: denied });
		await expect(
			WebAuthnP256.createCredential({ ...options, createFn: async () => null }),
		).rejects.toThrow("returned no credential");
	});

	const attestation = noAttestation.attestationObject;
	it.each([
		["truncated", attestation.slice(0, -2), "truncated"],
		// COSE alg -7 (0x26) becomes -8 (0x27), EdDSA.
		[
			"for another algorithm",
			attestation.replace("a5010203262001", "a5010203272001"),
			"not an ES256 key",
		],
		// Set the last bit of y.
		["off the curve", `${attestation.slice(0, -1)}1`, "not a point"],
		// Flags 0x59 become 0x19: no attested credential.
		[
			"without a credential",
			attestation.replace("2e4b559", "2e4b519"),
			"no attested credential",
		],
		["not a map", "0x00", "no authData"],
	])("rejects an attestation object that is %s", async (_, bad, message) => {
		expect(bad).not.toBe(attestation);
		await expect(
			WebAuthnP256.createCredential({
				...options,
				createFn: async () => registration(bad) as never,
			}),
		).rejects.toMatchObject({
			name: "CreateCredentialError",
			cause: { name: "InvalidAttestationError" },
			message: expect.stringContaining(message),
		});
	});
});

describe("getCredentialCreationOptions", () => {
	it("uses a fresh random challenge and an opaque account ID", () => {
		const build = () =>
			WebAuthnP256.getCredentialCreationOptions({
				rp: { id: rpId, name: "Example" },
				user: { name: "alice" },
			}).publicKey;
		const first = build();
		expect(first.challenge.length).toBe(32);
		expect(first.challenge).not.toEqual(build().challenge);
		expect(first.user).toEqual({
			id: new Uint8Array(Keccak256.hashString("alice")),
			name: "alice",
			displayName: "alice",
		});
	});

	it("passes every option through", () => {
		expect(
			WebAuthnP256.getCredentialCreationOptions({
				attestation: "direct",
				authenticatorSelection: { residentKey: "required" },
				challenge: "0x0102",
				excludeCredentialIds: ["AQI"],
				extensions: { credProps: true },
				rp: { id: rpId, name: "Example" },
				timeout: 5,
				user: { id: new Uint8Array([9]), name: "a", displayName: "Alice" },
			}),
		).toEqual({
			publicKey: {
				attestation: "direct",
				authenticatorSelection: {
					residentKey: "required",
					userVerification: "required",
				},
				challenge: new Uint8Array([1, 2]),
				excludeCredentials: [
					{ id: new Uint8Array([1, 2]), type: "public-key" },
				],
				extensions: { credProps: true },
				pubKeyCredParams: [{ type: "public-key", alg: -7 }],
				rp: { id: rpId, name: "Example" },
				timeout: 5,
				user: { id: new Uint8Array([9]), name: "a", displayName: "Alice" },
			},
		});
	});

	it("defaults the relying party to the page", () => {
		vi.stubGlobal("location", { hostname: rpId });
		vi.stubGlobal("document", { title: "Example" });
		const { publicKey } = WebAuthnP256.getCredentialCreationOptions({
			user: { name: "a" },
		});
		expect(publicKey.rp).toEqual({ id: rpId, name: "Example" });
	});
});

describe("getCredentialRequestOptions", () => {
	it("matches ox for one, several and no credential IDs", () => {
		for (const credentialId of ["AQI", ["AQI", "AwQ"], undefined]) {
			const options = { challenge, credentialId, rpId, timeout: 5 } as const;
			expect(WebAuthnP256.getCredentialRequestOptions(options)).toEqual(
				OxWebAuthnP256.getCredentialRequestOptions(options as never),
			);
		}
	});
});

describe("sign", () => {
	it("returns the low-s form of a high-s authenticator signature", async () => {
		// The section 16.2 signature has a high s.
		const { signature } = await WebAuthnP256.sign({
			challenge: noAttestation.challenge,
			getFn: async () => assertion(noAttestation) as never,
			rpId,
		});
		const s = Hex.toBigInt(Hex.fromBytes(signature.s));
		const original = BigInt(`0x${noAttestation.signature.slice(-64)}`);
		expect(original > CURVE_ORDER / 2n).toBe(true);
		expect(s).toBe(CURVE_ORDER - original);
	});

	it("locates the fields contracts read by index", async () => {
		const { metadata } = await WebAuthnP256.sign({
			challenge: noAttestation.challenge,
			getFn: async () => assertion(noAttestation) as never,
			rpId,
			userVerification: "discouraged",
		});
		expect(metadata.clientDataJSON.slice(metadata.typeIndex)).toMatch(
			/^"type":"webauthn.get"/,
		);
		expect(metadata.clientDataJSON.slice(metadata.challengeIndex)).toMatch(
			/^"challenge":"OcDnUhQX/,
		);
		expect(metadata.userVerificationRequired).toBe(false);
	});

	it("keeps the platform error as the cause", async () => {
		const denied = new DOMException("Dismissed", "NotAllowedError");
		const get = vi.fn(() => Promise.reject(denied));
		vi.stubGlobal("navigator", { credentials: { get } });
		await expect(WebAuthnP256.sign({ challenge, rpId })).rejects.toMatchObject({
			name: "SignCredentialError",
			cause: denied,
		});
		expect(get).toHaveBeenCalledOnce();
	});

	it("wraps a malformed option", async () => {
		await expect(
			WebAuthnP256.sign({
				challenge,
				credentialId: "not base64url!",
				getFn: async () => null,
				rpId,
			}),
		).rejects.toMatchObject({ name: "SignCredentialError" });
	});

	it("rejects client data that is not UTF-8", async () => {
		const bad = assertion(noAttestation);
		bad.response.clientDataJSON = new Uint8Array([0xff]).buffer;
		await expect(
			WebAuthnP256.sign({ challenge, getFn: async () => bad as never, rpId }),
		).rejects.toMatchObject({ name: "SignCredentialError" });
	});

	it("rejects a signature that is not DER", async () => {
		const bad = assertion(noAttestation);
		bad.response.signature = new ArrayBuffer(64);
		await expect(
			WebAuthnP256.sign({
				challenge,
				getFn: async () => bad as never,
				rpId,
			}),
		).rejects.toMatchObject({ name: "SignCredentialError" });
	});
});

describe("getSignPayload", () => {
	it("matches ox byte for byte", () => {
		const options = {
			challenge,
			crossOrigin: true,
			extraClientData: { topOrigin: "https://top.example" },
			flag: 0x1d,
			origin,
			rpId,
			signCount: 0xfffffffe,
		} as const;
		const ours = WebAuthnP256.getSignPayload(options);
		const theirs = OxWebAuthnP256.getSignPayload(options);
		expect(ours.metadata).toEqual(theirs.metadata);
		expect(Hex.fromBytes(ours.payload)).toBe(theirs.payload);
	});

	it("is what a Web Crypto key signs", async () => {
		const { privateKey, publicKey } = await WebCryptoP256.createKeyPair();
		const { metadata, payload } = WebAuthnP256.getSignPayload({
			challenge,
			origin,
			rpId,
		});
		const signature = await WebCryptoP256.sign({ payload, privateKey });
		expect(
			WebAuthnP256.verify({ challenge, metadata, publicKey, signature }),
		).toBe(true);
	});

	it("rejects a flag or counter that does not fit its field", () => {
		for (const bad of [{ flag: 256 }, { flag: -1 }, { signCount: 2 ** 32 }]) {
			expect(() => WebAuthnP256.getAuthenticatorData({ rpId, ...bad })).toThrow(
				RangeError,
			);
		}
	});
});

describe("verify", () => {
	it("accepts bytes or hex for the challenge and any listed origin", () => {
		const signed = softSign();
		expect(
			WebAuthnP256.verify({
				...signed,
				challenge: Hex.toBytes(challenge),
				origin: ["https://other.example", origin],
				rpId,
			}),
		).toBe(true);
	});

	it("rejects a different challenge, origin, relying party and key", () => {
		const signed = softSign();
		const other = P256.derivePublicKey(P256.randomPrivateKey());
		for (const change of [
			{ challenge: "0xdeadbeee" as const },
			{ challenge: "0xdeadbeef00" as const },
			{ origin: "https://evil.example" },
			{ origin: [] },
			{ rpId: "evil.example" },
			{ publicKey: other },
		]) {
			expect(WebAuthnP256.verify({ ...signed, ...change })).toBe(false);
		}
	});

	it("rejects client data that changed after signing", () => {
		const signed = softSign();
		const clientDataJSON = signed.metadata.clientDataJSON.replace("}", " }");
		expect(
			WebAuthnP256.verify({
				...signed,
				metadata: { ...signed.metadata, clientDataJSON },
			}),
		).toBe(false);
		expect(WebAuthnP256.verify(withClientData(() => clientDataJSON))).toBe(
			true,
		);
	});

	// Each case carries a valid signature, so only the client data check can
	// reject it.
	it.each<[string, (json: string) => string]>([
		["is not JSON", () => "not json"],
		["is null", () => "null"],
		[
			"is a registration",
			(json) => json.replace("webauthn.get", "webauthn.create"),
		],
		[
			"has a numeric challenge",
			(json) => json.replace(/"challenge":"[^"]*"/, '"challenge":1'),
		],
		[
			"has a challenge that is not base64url",
			(json) => json.replace(/"challenge":"[^"]*"/, '"challenge":"*"'),
		],
	])("rejects client data that %s", (_, edit) => {
		expect(WebAuthnP256.verify(withClientData(edit))).toBe(false);
	});

	// Each case carries a valid signature, so only the flag check can reject it.
	it.each([
		["user present and verified", 0x05, [], true],
		["backed up and eligible", 0x1d, [], true],
		["an extension map", 0x85, [0xa1, 0x61, 0x61, 0xf5], true],
		["no user presence", 0x04, [], false],
		["no user verification", 0x01, [], false],
		["backed up but not eligible", 0x15, [], false],
		["attested credential data", 0x45, [], false],
		["bytes without the extension flag", 0x05, [0xa0], false],
		["the extension flag without data", 0x85, [], false],
		["extension data that is not a map", 0x85, [0x01], false],
		["bytes after the extension map", 0x85, [0xa0, 0x00], false],
	])("authenticator data with %s", (_, flags, tail, valid) => {
		expect(WebAuthnP256.verify(setFlags(flags, tail))).toBe(valid);
	});

	it("rejects authenticator data shorter than its header", () => {
		expect(
			WebAuthnP256.verify(withAuthenticatorData((data) => data.slice(0, 36))),
		).toBe(false);
	});

	it("agrees with ox on a real assertion", async () => {
		const signed = softSign();
		expect(
			OxWebAuthnP256.verify({
				challenge,
				metadata: signed.metadata,
				publicKey: {
					prefix: 4,
					x: Hex.fromBytes(signed.publicKey.slice(0, 32)),
					y: Hex.fromBytes(signed.publicKey.slice(32)),
				},
				signature: {
					r: Hex.fromBytes(signed.signature.r),
					s: Hex.fromBytes(signed.signature.s),
				},
			} as never),
		).toBe(true);
	});
});

describe("decodeCbor", () => {
	const decode = (hex: string) => decodeCbor(Hex.toBytes(hex));

	// RFC 8949 appendix A.
	it.each([
		["0x17", 23],
		["0x1818", 24],
		["0x1903e8", 1000],
		["0x1a000f4240", 1000000],
		["0x1b000000e8d4a51000", 1000000000000],
		["0x3903e7", -1000],
		["0xf4", false],
		["0xf5", true],
		["0xf6", null],
		["0x4401020304", new Uint8Array([1, 2, 3, 4])],
		["0x62c3bc", "ü"],
		["0x8301820203820405", [1, [2, 3], [4, 5]]],
		[
			"0xa26161016162820203",
			new Map<string, unknown>([
				["a", 1],
				["b", [2, 3]],
			]),
		],
	])("decodes %s", (hex, value) => {
		expect(decode(hex)).toEqual({ value, end: (hex.length - 2) / 2 });
	});

	it.each([
		["empty input", "0x", "truncated"],
		["a truncated length", "0x19", "truncated"],
		["a truncated string", "0x4401", "truncated"],
		["an indefinite length", "0x5f4101ff", "indefinite"],
		["an unsafe integer", "0x1bffffffffffffffff", "too large"],
		["a repeated map key", "0xa201010102", "repeats a key"],
		[
			"a repeated byte-string key",
			"0xa2410101410102",
			"not an integer or text",
		],
		["a boolean map key", "0xa1f501", "not an integer or text"],
		["a reserved length", "0x5c", "indefinite or reserved"],
		["a tag", "0xc001", "unsupported"],
		["a half float with payload 20", "0xf90014", "unsupported"],
		["a half float with payload 21", "0xf90015", "unsupported"],
		["a single float with payload 22", "0xfa00000016", "unsupported"],
		["a two-byte simple value", "0xf814", "unsupported"],
		["invalid UTF-8", "0x61ff", "UTF-8"],
		["deep nesting", `0x${"81".repeat(64)}00`, "too deep"],
	])("rejects %s", (_, hex, message) => {
		expect(() => decode(hex)).toThrow(message);
	});
});

it("encodes the challenge as unpadded base64url", () => {
	const json = WebAuthnP256.getClientDataJSON({ challenge, origin });
	expect(json).toBe(
		'{"type":"webauthn.get","challenge":"3q2-7w","origin":"https://example.org","crossOrigin":false}',
	);
	expect(Base64.decodeUrlSafe(JSON.parse(json).challenge)).toEqual(
		Hex.toBytes(challenge),
	);
});
