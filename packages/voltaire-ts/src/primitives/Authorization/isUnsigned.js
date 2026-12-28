/**
 * Check if value is Unsigned
 *
 * Requires a bigint `chainId`, a bigint `nonce`, and an object `address` that
 * has a `bytes` property. A plain Uint8Array address has no `bytes` property,
 * so the result is false for it.
 *
 * Note: Type guards don't use this: pattern as they operate on unknown values
 *
 * @see https://voltaire.tevm.sh/primitives/authorization for Authorization documentation
 * @param {unknown} value - Value to check
 * @returns {boolean} True if value is Unsigned
 * @throws {never}
 * @example
 * ```javascript
 * import * as Authorization from './primitives/Authorization/index.js';
 * const value = { chainId: 1n, address: { bytes: new Uint8Array(20) }, nonce: 0n };
 * Authorization.isUnsigned(value); // true
 * Authorization.isUnsigned(null); // false
 * ```
 */
export function isUnsigned(value) {
	if (typeof value !== "object" || value === null) return false;
	const auth =
		/** @type {Partial<{chainId: bigint, address: any, nonce: bigint}>} */ (
			value
		);
	return (
		typeof auth.chainId === "bigint" &&
		typeof auth.address === "object" &&
		auth.address !== null &&
		"bytes" in auth.address &&
		typeof auth.nonce === "bigint"
	);
}
