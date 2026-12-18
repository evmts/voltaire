import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";

/**
 * Compute Keccak-256 hash and extract bit position for bloom filter
 *
 * Per Ethereum Yellow Paper: m(x, i) = KEC(x)[i, i + 1] mod 2048
 * Takes bytes at positions [0,1], [2,3], [4,5] from Keccak-256 hash
 * and converts each pair to a 16-bit big-endian integer mod 2048.
 *
 * @param {Uint8Array} keccakHash - Pre-computed Keccak-256 hash
 * @param {number} seed - Hash index (0, 1, or 2 for standard Ethereum bloom)
 * @param {number} m - Number of bits in filter (2048 for Ethereum)
 * @returns {number} Bit position in filter
 */
export function hashFromKeccak(keccakHash, seed, m) {
	// Standard Ethereum seeds 0..15 read directly from the 32-byte keccak digest.
	// For custom filters with k > 16, iteratively re-hash each 16-seed block so
	// extra hash functions do not collapse to 0.
	let digest = keccakHash;
	let rounds = seed >> 4;
	while (rounds > 0) {
		digest = keccak256(digest);
		rounds--;
	}
	const byteIndex = (seed & 15) * 2;
	const highByte = digest[byteIndex] ?? 0;
	const lowByte = digest[byteIndex + 1] ?? 0;

	// Convert to 16-bit big-endian integer and take modulo m
	const value = (highByte << 8) | lowByte;
	return value % m;
}

/**
 * Ethereum bloom filter hash function
 *
 * Per Ethereum Yellow Paper: m(x, i) = KEC(x)[i, i + 1] mod 2048
 * Computes Keccak-256 of item, then extracts bit position.
 *
 * Note: For efficiency, prefer computing keccak256 once and calling
 * hashFromKeccak() for each seed when adding/checking items.
 *
 * @param {Uint8Array} item - Item to hash
 * @param {number} seed - Hash index (0, 1, or 2 for standard Ethereum bloom)
 * @param {number} m - Number of bits in filter (2048 for Ethereum)
 * @returns {number} Bit position in filter
 */
export function hash(item, seed, m) {
	const keccakHash = keccak256(item);
	return hashFromKeccak(keccakHash, seed, m);
}
