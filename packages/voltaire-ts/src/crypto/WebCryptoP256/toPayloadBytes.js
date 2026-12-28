import { toBytes } from "../../primitives/Hex/toBytes.js";

/**
 * Copy a bytes-or-hex payload into an `ArrayBuffer`-backed view.
 *
 * Web Crypto rejects views over a `SharedArrayBuffer`, which WASM memory can be.
 *
 * @param {Uint8Array | string} payload
 * @returns {Uint8Array<ArrayBuffer>}
 */
export function toPayloadBytes(payload) {
	return new Uint8Array(
		typeof payload === "string" ? toBytes(payload) : payload,
	);
}
