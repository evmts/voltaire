/**
 * LeanSphincs — Keccak-256 Stateless Hash-Based Signatures (WOTS+ / XMSS / FORS)
 *
 * Byte-for-byte identical to `packages/voltaire-zig/src/crypto/lean_sphincs.zig`.
 */
export declare const N = 16;
export declare const W = 16;
export declare const WOTS_LEN1 = 32;
export declare const WOTS_LEN2 = 3;
export declare const WOTS_LEN = 35;
export declare const SEED_LENGTH = 48;
export declare const PUBLIC_KEY_LENGTH = 32;
export declare const SECRET_KEY_LENGTH = 64;
export type LeanSphincsPreset = "128f" | "128s";
export interface LeanSphincsParams {
    readonly id: number;
    readonly d: number;
    readonly hp: number;
    readonly h: number;
    readonly forsK: number;
    readonly forsA: number;
    readonly sigBytes: number;
}
export declare const PRESETS: Record<LeanSphincsPreset, LeanSphincsParams>;
export interface LeanSphincsKeyPair {
    readonly publicKey: Uint8Array;
    readonly secretKey: Uint8Array;
}
declare function keygen(seed?: Uint8Array, preset?: LeanSphincsPreset): LeanSphincsKeyPair;
declare function sign(message: Uint8Array, secretKey: Uint8Array, preset?: LeanSphincsPreset, optRand?: Uint8Array): Uint8Array;
declare function verify(signature: Uint8Array, message: Uint8Array, publicKey: Uint8Array, preset?: LeanSphincsPreset): boolean;
declare function deriveAddress(publicKey: Uint8Array): `0x${string}`;
export declare const LeanSphincs: {
    readonly N: 16;
    readonly W: 16;
    readonly WOTS_LEN: 35;
    readonly SEED_LENGTH: 48;
    readonly PUBLIC_KEY_LENGTH: 32;
    readonly SECRET_KEY_LENGTH: 64;
    readonly PRESETS: Record<LeanSphincsPreset, LeanSphincsParams>;
    readonly keygen: typeof keygen;
    readonly sign: typeof sign;
    readonly verify: typeof verify;
    readonly deriveAddress: typeof deriveAddress;
};
export {};
//# sourceMappingURL=index.d.ts.map