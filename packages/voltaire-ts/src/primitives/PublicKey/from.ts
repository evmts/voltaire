import { isValidPublicKey } from "../../crypto/Secp256k1/isValidPublicKey.js";
import {
	InvalidFormatError,
	InvalidLengthError,
} from "../errors/ValidationError.js";
import { parseHexByte } from "../Hex/parseHexByte.js";
import type { PublicKeyType } from "./PublicKeyType.js";

const HEX_REGEX = /^[0-9a-fA-F]+$/;

/**
 * Create PublicKey from hex string
 *
 * @see https://voltaire.tevm.sh/primitives/public-key for PublicKey documentation
 * @param hex - Hex string (64 bytes uncompressed)
 * @returns Public key
 * @throws {InvalidFormatError} If hex string format is invalid, or the key is not a point on the secp256k1 curve
 * @throws {InvalidLengthError} If hex is not 64 bytes
 *
 * @example
 * ```typescript
 * const pk = PublicKey.from("0x1234...");
 * ```
 */
export function from(hex: string): PublicKeyType {
	if (typeof hex !== "string") {
		throw new InvalidFormatError("Public key hex must be a string", {
			value: hex,
			expected: "Valid 128-char hex string",
			code: -32602,
			docsPath: "/primitives/public-key/from#error-handling",
		});
	}
	const hexStr = hex.startsWith("0x") ? hex.slice(2) : hex;
	if (!HEX_REGEX.test(hexStr)) {
		throw new InvalidFormatError("Invalid hex string", {
			value: hex,
			expected: "Valid hex string",
			code: -32602,
			docsPath: "/primitives/public-key/from#error-handling",
		});
	}
	if (hexStr.length !== 128) {
		throw new InvalidLengthError(
			`Public key must be 64 bytes (128 hex chars), got ${hexStr.length}`,
			{
				value: hexStr.length,
				expected: "128 hex characters (64 bytes)",
				code: -32602,
				docsPath: "/primitives/public-key/from#error-handling",
			},
		);
	}
	const bytes = new Uint8Array(64);
	for (let i = 0; i < 64; i++) {
		bytes[i] = parseHexByte(hexStr, i * 2);
	}
	if (!isValidPublicKey(bytes)) {
		throw new InvalidFormatError("Public key is not on the secp256k1 curve", {
			value: hex,
			expected: "Valid secp256k1 public key",
			code: -32602,
			docsPath: "/primitives/public-key/from#error-handling",
		});
	}
	// Validated secp256k1 public key matches PublicKeyType structurally
	return bytes as unknown as PublicKeyType;
}
