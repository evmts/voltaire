import { parseHexByte } from "../primitives/Hex/parseHexByte.js";

/**
 * Convert even-length hex string to Uint8Array
 * @param {string} hex
 * @returns {Uint8Array}
 */
export function hexToBytes(hex) {
	const cleanHex =
		hex.startsWith("0x") || hex.startsWith("0X") ? hex.slice(2) : hex;
	if (cleanHex.length % 2 !== 0) {
		throw new Error(`Invalid hex string: odd length (${cleanHex.length})`);
	}
	const bytes = new Uint8Array(cleanHex.length / 2);
	for (let i = 0; i < bytes.length; i++) {
		bytes[i] = parseHexByte(cleanHex, i * 2);
	}
	return bytes;
}
