export type MlDsaLevel = "44" | "65" | "87";
export interface MlDsaKeyPair {
    readonly publicKey: Uint8Array;
    readonly secretKey: Uint8Array;
}
export interface MlDsaScheme {
    readonly level: MlDsaLevel;
    readonly publicKeyLength: number;
    readonly secretKeyLength: number;
    readonly signatureLength: number;
    readonly seedLength: 32;
    keygen(seed?: Uint8Array): MlDsaKeyPair;
    getPublicKey(secretKey: Uint8Array): Uint8Array;
    sign(message: Uint8Array, secretKey: Uint8Array, context?: Uint8Array, extraEntropy?: Uint8Array | false): Uint8Array;
    verify(signature: Uint8Array, message: Uint8Array, publicKey: Uint8Array, context?: Uint8Array): boolean;
    deriveAddress(publicKey: Uint8Array): `0x${string}`;
}
export declare const MlDsa44: MlDsaScheme;
export declare const MlDsa65: MlDsaScheme;
export declare const MlDsa87: MlDsaScheme;
export declare const MlDsa: {
    readonly MlDsa44: MlDsaScheme;
    readonly MlDsa65: MlDsaScheme;
    readonly MlDsa87: MlDsaScheme;
    readonly forLevel: (level: MlDsaLevel) => MlDsaScheme;
};
//# sourceMappingURL=index.d.ts.map