import { encodeUrlSafe } from "../../primitives/Base64/encodeUrlSafe.js";
import { browser } from "./browser.js";
import { toBytes } from "./toBytes.js";

/**
 * Build the client data a browser would pass to the authenticator
 *
 * Use it in tests and simulations. A real browser returns its own.
 *
 * @see https://voltaire.tevm.sh/crypto/webauthn-p256 for WebAuthnP256 documentation
 * @since 0.8.0
 * @param {import('./WebAuthnP256Type.js').GetClientDataJSONOptions} options - Challenge, origin and ceremony type
 * @returns {string} Serialized client data
 * @throws {InvalidFormatError} If a string challenge is not valid hex
 * @example
 * ```javascript
 * import * as WebAuthnP256 from './crypto/WebAuthnP256/index.js';
 * const json = WebAuthnP256.getClientDataJSON({
 *   challenge: '0xdeadbeef',
 *   origin: 'https://example.com',
 * });
 * // {"type":"webauthn.get","challenge":"3q2-7w","origin":"https://example.com","crossOrigin":false}
 * ```
 */
export function getClientDataJSON(options) {
	return JSON.stringify({
		type: options.type ?? "webauthn.get",
		challenge: encodeUrlSafe(toBytes(options.challenge)),
		origin: options.origin ?? browser.location.origin,
		crossOrigin: options.crossOrigin ?? false,
		...options.extraClientData,
	});
}
