/**
 * Deterministic corpus generation. Every input is a pure function of a seed,
 * so the parity corpus and timed batches are identical across runs, machines
 * and processes (the cold-phase child processes rebuild the same inputs).
 */

/** LCG byte stream (Numerical Recipes constants); matches the suite's historical fixtures. */
export function seededBytes(len: number, seed: number): Uint8Array {
	const out = new Uint8Array(len);
	let s = seed >>> 0 || 1;
	for (let i = 0; i < len; i++) {
		s = (Math.imul(s, 1664525) + 1013904223) >>> 0;
		out[i] = (s >>> 24) & 0xff;
	}
	return out;
}

/** Deterministic integer in [0, n). */
export function seededInt(n: number, seed: number): number {
	const b = seededBytes(4, seed);
	return (((b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3]) >>> 0) % n;
}

export function filled(len: number, byte: number): Uint8Array {
	return new Uint8Array(len).fill(byte);
}

export function bigFromBytes(b: Uint8Array): bigint {
	let n = 0n;
	for (const x of b) n = (n << 8n) | BigInt(x);
	return n;
}

export const SECP256K1_N = 0xfffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141n;

export function bytes32(n: bigint): Uint8Array {
	const out = new Uint8Array(32);
	let v = n;
	for (let i = 31; i >= 0; i--) {
		out[i] = Number(v & 0xffn);
		v >>= 8n;
	}
	return out;
}

/** Valid secp256k1 private key: seeded value reduced into [1, n-1]. */
export function seededPrivateKey(seed: number): Uint8Array {
	return bytes32((bigFromBytes(seededBytes(32, seed)) % (SECP256K1_N - 1n)) + 1n);
}

/** Edge-case private keys: 1, 2, n-1, n-2, 2^128. */
export const EDGE_PRIVATE_KEYS: readonly Uint8Array[] = [
	bytes32(1n),
	bytes32(2n),
	bytes32(SECP256K1_N - 1n),
	bytes32(SECP256K1_N - 2n),
	bytes32(1n << 128n),
];

/** `count` seeded byte strings of length `len`, preceded by all-zero and all-0xff edge cases. */
export function byteCorpus(len: number, count: number, seed: number): Uint8Array[] {
	const out = [filled(len, 0), filled(len, 0xff)];
	for (let i = 0; i < count; i++) out.push(seededBytes(len, seed + i));
	return out;
}
