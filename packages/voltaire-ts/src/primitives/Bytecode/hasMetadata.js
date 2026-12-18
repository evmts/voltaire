/**
 * Check if bytecode contains CBOR metadata
 *
 * Solidity compiler includes CBOR-encoded metadata at the end of bytecode.
 *
 * @param {import('./BytecodeType.js').BrandedBytecode} code - Bytecode to check
 * @returns {boolean} true if metadata is present
 *
 * @example
 * ```typescript
 * const code = new Uint8Array([...bytecode, 0xa2, 0x64, ...metadata]);
 * Bytecode.hasMetadata(code); // true
 * ```
 */
export function hasMetadata(code) {
	// Solidity metadata ends with a 2-byte big-endian CBOR length marker
	if (code.length < 2) return false;

	const b0 = code[code.length - 2] ?? 0;
	const b1 = code[code.length - 1] ?? 0;
	// Check for common metadata length markers
	return b0 === 0x00 && b1 >= 0x20 && b1 <= 0x40;
}
