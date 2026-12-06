import { Address } from "../primitives/Address/index.js";
import { fromBytes } from "../primitives/Hex/fromBytes.js";
import { toBytes } from "../primitives/Hex/toBytes.js";
import type { PrivateKeyType } from "../primitives/PrivateKey/PrivateKeyType.js";
import { Hash as PersonalMessageHash } from "../primitives/SignedData/hash.js";
import { hash } from "./Keccak256/hash.js";
import { LeanSphincs, type LeanSphincsPreset } from "./LeanSphincs/index.js";
import { MlDsa, type MlDsaLevel } from "./MlDsa/index.js";
import { MlKem, type MlKemLevel } from "./MlKem/index.js";
import { isValidPrivateKey } from "./Secp256k1/isValidPrivateKey.js";
import { sign } from "./Secp256k1/sign.js";

type Hex = `0x${string}`;
type Failure<Tag extends string> = {
	readonly _tag: Tag;
	readonly message: string;
};
export type InvalidPrivateKey = Failure<"InvalidPrivateKey">;
export type InvalidHex = Failure<"InvalidHex">;
export type CryptoFailure =
	| Failure<"InvalidCryptoInput">
	| Failure<"CryptoBackendFailure">;
export type CryptoResult<A, E = CryptoFailure> =
	| { readonly ok: true; readonly value: A }
	| { readonly ok: false; readonly error: E };

function bytes(hex: Hex): CryptoResult<Uint8Array, InvalidHex> {
	try {
		return { ok: true, value: toBytes(hex) };
	} catch {
		return {
			ok: false,
			error: {
				_tag: "InvalidHex",
				message: "Expected a byte-aligned hex string",
			},
		};
	}
}

function privateKey(hex: Hex): CryptoResult<PrivateKeyType, InvalidPrivateKey> {
	const key = bytes(hex);
	if (!key.ok || !isValidPrivateKey(key.value)) {
		return {
			ok: false,
			error: {
				_tag: "InvalidPrivateKey",
				message: "Expected a valid secp256k1 private scalar",
			},
		};
	}
	return { ok: true, value: key.value as PrivateKeyType };
}

function run<A>(operation: string, apply: () => A): CryptoResult<A> {
	try {
		return { ok: true, value: apply() };
	} catch (cause) {
		// Backends may attach input bytes to errors. Only expose the operation.
		const input = cause instanceof RangeError;
		return {
			ok: false,
			error: input
				? {
						_tag: "InvalidCryptoInput",
						message: `Invalid input for ${operation}`,
					}
				: { _tag: "CryptoBackendFailure", message: `${operation} failed` },
		};
	}
}

const personalHash = PersonalMessageHash({ keccak256: hash });

/** The framework-independent crypto interface consumed by Ethereum signers and codecs. */
export const voltaireCrypto = {
	/** @throws {never} Expected failures are returned as values. */
	keccak256(data: Uint8Array) {
		return run("keccak256", () => hash(data));
	},
	/** @throws {never} Expected failures are returned as values. */
	keccak256Hex(data: Hex): CryptoResult<Hex, InvalidHex | CryptoFailure> {
		const decoded = bytes(data);
		if (!decoded.ok) return decoded;
		return run("keccak256", () => fromBytes(hash(decoded.value)));
	},
	/** @throws {never} Expected failures are returned as values. */
	personalMessageHash(message: Uint8Array) {
		return run("personalMessageHash", () => personalHash(message));
	},
	/** @throws {never} Expected failures are returned as values. */
	addressFromPrivateKey(
		hex: Hex,
	): CryptoResult<Hex, InvalidPrivateKey | CryptoFailure> {
		const key = privateKey(hex);
		if (!key.ok) return key;
		return run("addressFromPrivateKey", () =>
			Address.toHex(Address.fromPrivateKey(key.value)),
		);
	},
	/** @throws {never} Expected failures are returned as values. */
	signPersonalMessage(
		hex: Hex,
		message: Hex,
	): CryptoResult<Hex, InvalidHex | InvalidPrivateKey | CryptoFailure> {
		const key = privateKey(hex);
		if (!key.ok) return key;
		const data = bytes(message);
		if (!data.ok) return data;
		return run("signPersonalMessage", () => {
			const sig = sign(personalHash(data.value), key.value);
			const result = new Uint8Array(65);
			result.set(sig.r);
			result.set(sig.s, 32);
			result[64] = sig.v;
			return fromBytes(result);
		});
	},
	/** @throws {never} Expected failures are returned as values. */
	mlDsaKeygen(level: MlDsaLevel, seed?: Uint8Array) {
		return run("mlDsaKeygen", () => MlDsa.forLevel(level).keygen(seed));
	},
	/** @throws {never} Expected failures are returned as values. */
	mlDsaGetPublicKey(level: MlDsaLevel, key: Uint8Array) {
		return run("mlDsaGetPublicKey", () =>
			MlDsa.forLevel(level).getPublicKey(key),
		);
	},
	/** @throws {never} Expected failures are returned as values. */
	mlDsaSign(
		level: MlDsaLevel,
		message: Uint8Array,
		key: Uint8Array,
		context?: Uint8Array,
	) {
		return run("mlDsaSign", () =>
			MlDsa.forLevel(level).sign(message, key, context),
		);
	},
	/** @throws {never} Expected failures are returned as values. */
	mlDsaVerify(
		level: MlDsaLevel,
		signature: Uint8Array,
		message: Uint8Array,
		key: Uint8Array,
		context?: Uint8Array,
	) {
		return run("mlDsaVerify", () =>
			MlDsa.forLevel(level).verify(signature, message, key, context),
		);
	},
	/** @throws {never} Expected failures are returned as values. */
	mlDsaDeriveAddress(level: MlDsaLevel, key: Uint8Array) {
		return run("mlDsaDeriveAddress", () =>
			MlDsa.forLevel(level).deriveAddress(key),
		);
	},
	/** @throws {never} Expected failures are returned as values. */
	mlKemKeygen(level: MlKemLevel, seed?: Uint8Array) {
		return run("mlKemKeygen", () => MlKem.forLevel(level).keygen(seed));
	},
	/** @throws {never} Expected failures are returned as values. */
	mlKemEncapsulate(
		level: MlKemLevel,
		publicKey: Uint8Array,
		seed?: Uint8Array,
	) {
		return run("mlKemEncapsulate", () =>
			MlKem.forLevel(level).encapsulate(publicKey, seed),
		);
	},
	/** @throws {never} Expected failures are returned as values. */
	mlKemDecapsulate(level: MlKemLevel, cipherText: Uint8Array, key: Uint8Array) {
		return run("mlKemDecapsulate", () =>
			MlKem.forLevel(level).decapsulate(cipherText, key),
		);
	},
	/** @throws {never} Expected failures are returned as values. */
	leanSphincsKeygen(seed: Uint8Array, preset?: LeanSphincsPreset) {
		return run("leanSphincsKeygen", () => LeanSphincs.keygen(seed, preset));
	},
	/** @throws {never} Expected failures are returned as values. */
	leanSphincsSign(
		message: Uint8Array,
		key: Uint8Array,
		preset?: LeanSphincsPreset,
	) {
		return run("leanSphincsSign", () => LeanSphincs.sign(message, key, preset));
	},
	/** @throws {never} Expected failures are returned as values. */
	leanSphincsVerify(
		signature: Uint8Array,
		message: Uint8Array,
		key: Uint8Array,
		preset?: LeanSphincsPreset,
	) {
		return run("leanSphincsVerify", () =>
			LeanSphincs.verify(signature, message, key, preset),
		);
	},
	/** @throws {never} Expected failures are returned as values. */
	leanSphincsDeriveAddress(key: Uint8Array) {
		return run("leanSphincsDeriveAddress", () =>
			LeanSphincs.deriveAddress(key),
		);
	},
};
export type CryptoService = typeof voltaireCrypto;
