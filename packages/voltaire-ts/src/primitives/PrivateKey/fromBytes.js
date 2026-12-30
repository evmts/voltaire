import { isValidPrivateKey } from "../../crypto/Secp256k1/isValidPrivateKey.js";
import { InvalidLengthError, InvalidRangeError } from "../errors/index.js";

/**
 * Create PrivateKey from raw bytes
 *
 * @see https://voltaire.tevm.sh/primitives/private-key for PrivateKey documentation
 * @param {Uint8Array} bytes - Raw bytes (must be 32 bytes)
 * @returns {import('./PrivateKeyType.js').PrivateKeyType} Private key
 * @throws {InvalidLengthError} If bytes is not a 32-byte Uint8Array
 * @throws {InvalidRangeError} If private key is out of range [1, n-1]
 *
 * @example
 * ```javascript
 * import * as PrivateKey from './primitives/PrivateKey/index.js';
 * const bytes = new Uint8Array(32).fill(1); // all zeros is out of range
 * const privateKey = PrivateKey.fromBytes(bytes);
 * ```
 */
export function fromBytes(bytes) {
	if (!(bytes instanceof Uint8Array)) {
		throw new InvalidLengthError("Private key must be a 32-byte Uint8Array", {
			code: "PRIVATE_KEY_INVALID_LENGTH",
			value: bytes,
			expected: "32 bytes",
			docsPath: "/primitives/private-key",
		});
	}
	if (bytes.length !== 32) {
		throw new InvalidLengthError(
			`Private key must be 32 bytes, got ${bytes.length}`,
			{
				code: "PRIVATE_KEY_INVALID_LENGTH",
				value: bytes,
				expected: "32 bytes",
				context: { actualLength: bytes.length },
				docsPath: "/primitives/private-key",
			},
		);
	}
	if (!isValidPrivateKey(bytes)) {
		throw new InvalidRangeError("Private key must be in range [1, n-1]", {
			code: "PRIVATE_KEY_INVALID_RANGE",
			value: bytes,
			expected: "Private key in range [1, n-1]",
			docsPath: "/primitives/private-key",
		});
	}
	return /** @type {import('./PrivateKeyType.js').PrivateKeyType} */ (
		new Uint8Array(bytes)
	);
}
