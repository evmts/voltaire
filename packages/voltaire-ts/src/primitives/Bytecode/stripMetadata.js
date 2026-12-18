import { hasMetadata } from "./hasMetadata.js";

/**
 * Extract bytecode without metadata
 *
 * @param {import('./BytecodeType.js').BrandedBytecode} code - Bytecode with metadata
 * @returns {import('./BytecodeType.js').BrandedBytecode} Bytecode without metadata
 *
 * @example
 * ```typescript
 * const withMeta = new Uint8Array([...bytecode, ...metadata]);
 * const without = Bytecode.stripMetadata(withMeta);
 * ```
 */
export function stripMetadata(code) {
	if (!hasMetadata(code)) return code;

	// Last 2 bytes indicate big-endian CBOR metadata length
	const len =
		((code[code.length - 2] ?? 0) << 8) | (code[code.length - 1] ?? 0);
	const stripCount = len + 2;
	const cutIndex = Math.max(0, code.length - stripCount);
	return /** @type {import('./BytecodeType.js').BrandedBytecode} */ (
		code.slice(0, cutIndex)
	);
}
