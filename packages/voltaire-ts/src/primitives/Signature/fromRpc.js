import { parseHexByte } from "../Hex/parseHexByte.js";
import { InvalidSignatureFormatError } from "./errors.js";
import { fromSecp256k1 } from "./fromSecp256k1.js";

/**
 * Parse a 32-byte hex component from an RPC signature object
 * @param {unknown} hex
 * @param {string} field
 * @returns {Uint8Array}
 */
function parseComponent(hex, field) {
	if (typeof hex !== "string") {
		throw new InvalidSignatureFormatError(
			`RPC signature ${field} must be a hex string`,
			{ value: hex, expected: "hex string" },
		);
	}
	const stripped =
		hex.startsWith("0x") || hex.startsWith("0X") ? hex.slice(2) : hex;
	if (!/^[0-9a-fA-F]{1,64}$/.test(stripped)) {
		throw new InvalidSignatureFormatError(
			`Invalid RPC signature ${field} hex: ${hex}`,
			{ value: hex, expected: "1-64 hex characters" },
		);
	}
	const padded = stripped.padStart(64, "0");
	const bytes = new Uint8Array(32);
	for (let i = 0; i < 32; i++) {
		bytes[i] = parseHexByte(padded, i * 2);
	}
	return bytes;
}

const HEX_INT_REGEX = /^(?:0x|0X)?[0-9a-fA-F]+$/;

/**
 * Parse a hex string or number into an integer, throwing on malformed strings.
 * @param {string | number} raw
 * @param {string} field
 * @param {string} expected
 * @returns {number}
 */
function parseRpcInt(raw, field, expected) {
	if (typeof raw !== "string") return raw;
	if (!HEX_INT_REGEX.test(raw)) {
		throw new InvalidSignatureFormatError(
			`Invalid RPC signature ${field}: ${raw}`,
			{ value: raw, expected },
		);
	}
	return Number.parseInt(raw, 16);
}

/**
 * Resolve v from explicit `v` or `yParity`.
 * @param {string | number | undefined} v
 * @param {string | number | undefined} yParity
 * @returns {number | undefined}
 */
function parseRecoveryValue(v, yParity) {
	if (v !== undefined) {
		const vValue = parseRpcInt(v, "v", "integer or hex string");
		if (!Number.isSafeInteger(vValue) || vValue < 0) {
			throw new InvalidSignatureFormatError(`Invalid RPC signature v: ${v}`, {
				value: v,
				expected: "integer or hex string",
			});
		}
		return vValue;
	}
	if (yParity === undefined) return undefined;
	const yParityNum = parseRpcInt(yParity, "yParity", "0 or 1");
	if (yParityNum !== 0 && yParityNum !== 1) {
		throw new InvalidSignatureFormatError(
			`Invalid RPC signature yParity: ${yParity}`,
			{ value: yParity, expected: "0 or 1" },
		);
	}
	return 27 + yParityNum;
}

/**
 * Create Signature from RPC format
 *
 * If v is present, it is used and yParity is ignored.
 *
 * @see https://voltaire.tevm.sh/primitives/signature for Signature documentation
 * @param {{ r: string, s: string, yParity?: string | number, v?: string | number }} rpc - RPC format signature
 * @returns {import('./SignatureType.js').SignatureType} Signature
 * @throws {InvalidSignatureFormatError} If rpc is not an object, r or s is not a string of 1 to 64 hex digits, v is not a non-negative safe integer, or yParity is not 0 or 1
 *
 * @example
 * ```javascript
 * import * as Signature from './primitives/Signature/index.js';
 * const sig = Signature.fromRpc({
 *   r: '0x...',
 *   s: '0x...',
 *   yParity: '0x0'
 * });
 * ```
 */
export function fromRpc(rpc) {
	if (!rpc || typeof rpc !== "object") {
		throw new InvalidSignatureFormatError("RPC signature must be an object", {
			value: rpc,
			expected: "{ r, s, v?, yParity? }",
		});
	}
	const rBytes = parseComponent(rpc.r, "r");
	const sBytes = parseComponent(rpc.s, "s");
	const vValue = parseRecoveryValue(rpc.v, rpc.yParity);

	return fromSecp256k1(rBytes, sBytes, vValue);
}
