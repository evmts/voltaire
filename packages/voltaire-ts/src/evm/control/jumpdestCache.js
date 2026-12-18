/**
 * O(1) cached JUMPDEST bitmap lookup per bytecode buffer (WeakMap-cached).
 * Eliminates O(N^2) linear bytecode scans in tight EVM JUMP/JUMPI loops.
 */

/** @type {WeakMap<Uint8Array, Uint8Array>} */
const jumpdestCache = new WeakMap();

/**
 * Build a packed bitset of valid JUMPDEST positions for EVM bytecode.
 * @param {Uint8Array} bytecode
 * @returns {Uint8Array}
 */
function buildJumpdestBitset(bytecode) {
	const bitset = new Uint8Array((bytecode.length + 7) >> 3);
	let i = 0;
	while (i < bytecode.length) {
		const op = bytecode[i] ?? 0;
		if (op === 0x5b) {
			bitset[i >> 3] = (bitset[i >> 3] ?? 0) | (1 << (i & 7));
			i += 1;
		} else if (op >= 0x60 && op <= 0x7f) {
			i += 1 + (op - 0x5f);
		} else {
			i += 1;
		}
	}
	return bitset;
}

/**
 * Check if `destPc` is a valid JUMPDEST in `bytecode` in O(1) amortized time.
 * @param {Uint8Array} bytecode
 * @param {number} destPc
 * @returns {boolean}
 */
export function isValidJumpDestCached(bytecode, destPc) {
	if (destPc < 0 || destPc >= bytecode.length || bytecode[destPc] !== 0x5b) {
		return false;
	}
	let bitset = jumpdestCache.get(bytecode);
	if (!bitset) {
		bitset = buildJumpdestBitset(bytecode);
		jumpdestCache.set(bytecode, bitset);
	}
	return (((bitset[destPc >> 3] ?? 0) >>> (destPc & 7)) & 1) === 1;
}
