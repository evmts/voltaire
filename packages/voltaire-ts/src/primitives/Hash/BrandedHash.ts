import type { brand } from "../../brand.js";

export type HashType = Uint8Array & {
	readonly [brand]: "Hash";
};

/** Alias for HashType - for backwards compatibility */
export type BrandedHash = HashType;

/**
 * Inputs that can be converted to Hash
 */
export type HashLike = HashType | bigint | string | Uint8Array;

/**
 * Brand symbol for type safety
 */
export const hashSymbol = Symbol("Hash");

/**
 * Hash size in bytes (32 bytes = 256 bits)
 */
export const SIZE = 32;

/**
 * Zero hash constant (32 zero bytes)
 */
export const ZERO: HashType = new Uint8Array(SIZE) as HashType;
