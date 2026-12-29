import { toBytes as hexToBytes } from "../../primitives/Hex/toBytes.js";

/**
 * Copy a bytes-or-hex value into an `ArrayBuffer`-backed view, the only kind
 * the WebAuthn API accepts.
 *
 * @param {Uint8Array | string} value
 * @returns {Uint8Array<ArrayBuffer>}
 */
export function toBytes(value) {
	return new Uint8Array(typeof value === "string" ? hexToBytes(value) : value);
}
