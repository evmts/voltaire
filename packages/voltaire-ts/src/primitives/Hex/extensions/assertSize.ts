import { InvalidLengthError } from "../../errors/index.js";
import type { HexType } from "../HexType.js";

/**
 * Assert that hex value has a specific size, throws if not
 * Voltaire extension - not available in Ox
 *
 * @see https://voltaire.tevm.sh/primitives/hex for Hex documentation
 * @since 0.0.0
 * @param value - Hex value to check
 * @param size - Expected size in bytes
 * @returns Nothing
 * @throws {InvalidLengthError} If hex value doesn't have the specified size
 * @example
 * ```typescript
 * import * as Hex from './primitives/Hex/index.js';
 * Hex.assertSize('0x1234', 2); // No error
 * Hex.assertSize('0x1234', 4); // Throws error
 * ```
 */
export function assertSize(value: HexType, size: number): void {
	const actualSize = (value.length - 2) / 2;
	if (actualSize !== size) {
		throw new InvalidLengthError(
			`Expected ${size} bytes, got ${actualSize} bytes`,
			{
				code: -32602,
				value,
				expected: `${size} bytes`,
				context: { actualSize, targetSize: size },
				docsPath: "/primitives/hex#error-handling",
			},
		);
	}
}
