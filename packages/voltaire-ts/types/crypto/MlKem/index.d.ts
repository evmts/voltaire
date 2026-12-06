export type MlKemLevel = "512" | "768" | "1024";
export interface MlKemKeyPair {
    readonly publicKey: Uint8Array;
    readonly secretKey: Uint8Array;
}
export interface MlKemEncapsulation {
    readonly cipherText: Uint8Array;
    readonly sharedSecret: Uint8Array;
}
export interface MlKemScheme {
    readonly level: MlKemLevel;
    readonly publicKeyLength: number;
    readonly secretKeyLength: number;
    readonly cipherTextLength: number;
    readonly sharedSecretLength: 32;
    readonly seedLength: 64;
    keygen(seed?: Uint8Array): MlKemKeyPair;
    encapsulate(publicKey: Uint8Array, seed?: Uint8Array): MlKemEncapsulation;
    decapsulate(cipherText: Uint8Array, secretKey: Uint8Array): Uint8Array;
}
export declare const MlKem512: MlKemScheme;
export declare const MlKem768: MlKemScheme;
export declare const MlKem1024: MlKemScheme;
export declare const MlKem: {
    readonly MlKem512: MlKemScheme;
    readonly MlKem768: MlKemScheme;
    readonly MlKem1024: MlKemScheme;
    readonly forLevel: (level: MlKemLevel) => MlKemScheme;
};
//# sourceMappingURL=index.d.ts.map