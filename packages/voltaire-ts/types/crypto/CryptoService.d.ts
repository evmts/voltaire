import { type LeanSphincsPreset } from "./LeanSphincs/index.js";
import { type MlDsaLevel } from "./MlDsa/index.js";
import { type MlKemLevel } from "./MlKem/index.js";
type Hex = `0x${string}`;
type Failure<Tag extends string> = {
    readonly _tag: Tag;
    readonly message: string;
};
export type InvalidPrivateKey = Failure<"InvalidPrivateKey">;
export type InvalidHex = Failure<"InvalidHex">;
export type CryptoFailure = Failure<"InvalidCryptoInput"> | Failure<"CryptoBackendFailure">;
export type CryptoResult<A, E = CryptoFailure> = {
    readonly ok: true;
    readonly value: A;
} | {
    readonly ok: false;
    readonly error: E;
};
/** The framework-independent crypto interface consumed by Ethereum signers and codecs. */
export declare const voltaireCrypto: {
    /** @throws {never} Expected failures are returned as values. */
    keccak256(data: Uint8Array): CryptoResult<import("./index.js").Keccak256Hash, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    keccak256Hex(data: Hex): CryptoResult<Hex, InvalidHex | CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    personalMessageHash(message: Uint8Array): CryptoResult<import("../primitives/Hash/HashType.js").HashType, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    addressFromPrivateKey(hex: Hex): CryptoResult<Hex, InvalidPrivateKey | CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    signPersonalMessage(hex: Hex, message: Hex): CryptoResult<Hex, InvalidHex | InvalidPrivateKey | CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    mlDsaKeygen(level: MlDsaLevel, seed?: Uint8Array): CryptoResult<import("./MlDsa/index.js").MlDsaKeyPair, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    mlDsaGetPublicKey(level: MlDsaLevel, key: Uint8Array): CryptoResult<Uint8Array<ArrayBufferLike>, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    mlDsaSign(level: MlDsaLevel, message: Uint8Array, key: Uint8Array, context?: Uint8Array): CryptoResult<Uint8Array<ArrayBufferLike>, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    mlDsaVerify(level: MlDsaLevel, signature: Uint8Array, message: Uint8Array, key: Uint8Array, context?: Uint8Array): CryptoResult<boolean, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    mlDsaDeriveAddress(level: MlDsaLevel, key: Uint8Array): CryptoResult<`0x${string}`, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    mlKemKeygen(level: MlKemLevel, seed?: Uint8Array): CryptoResult<import("./MlKem/index.js").MlKemKeyPair, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    mlKemEncapsulate(level: MlKemLevel, publicKey: Uint8Array, seed?: Uint8Array): CryptoResult<import("./MlKem/index.js").MlKemEncapsulation, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    mlKemDecapsulate(level: MlKemLevel, cipherText: Uint8Array, key: Uint8Array): CryptoResult<Uint8Array<ArrayBufferLike>, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    leanSphincsKeygen(seed: Uint8Array, preset?: LeanSphincsPreset): CryptoResult<import("./LeanSphincs/index.js").LeanSphincsKeyPair, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    leanSphincsSign(message: Uint8Array, key: Uint8Array, preset?: LeanSphincsPreset): CryptoResult<Uint8Array<ArrayBufferLike>, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    leanSphincsVerify(signature: Uint8Array, message: Uint8Array, key: Uint8Array, preset?: LeanSphincsPreset): CryptoResult<boolean, CryptoFailure>;
    /** @throws {never} Expected failures are returned as values. */
    leanSphincsDeriveAddress(key: Uint8Array): CryptoResult<`0x${string}`, CryptoFailure>;
};
export type CryptoService = typeof voltaireCrypto;
export {};
//# sourceMappingURL=CryptoService.d.ts.map