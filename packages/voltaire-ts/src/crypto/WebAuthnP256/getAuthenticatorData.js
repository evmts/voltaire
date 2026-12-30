import { fromBytes } from "../../primitives/Hex/fromBytes.js";
import { hash as sha256 } from "../SHA256/hash.js";
import { browser } from "./browser.js";

const FLAG_USER_PRESENT_AND_VERIFIED = 0x05;

/**
 * Build the authenticator data an authenticator would sign
 *
 * Use it in tests and simulations. A real authenticator returns its own.
 *
 * @see https://voltaire.tevm.sh/crypto/webauthn-p256 for WebAuthnP256 documentation
 * @since 0.8.0
 * @param {import('./WebAuthnP256Type.js').GetAuthenticatorDataOptions} [options] - Relying party, flags and counter
 * @returns {`0x${string}`} 37 bytes as hex: `SHA-256(rpId) || flags || signCount`
 * @throws {RangeError} If `flag` is not a byte or `signCount` is not a 32-bit unsigned integer
 * @example
 * ```javascript
 * import * as WebAuthnP256 from './crypto/WebAuthnP256/index.js';
 * const data = WebAuthnP256.getAuthenticatorData({ rpId: 'example.com' });
 * ```
 */
export function getAuthenticatorData(options = {}) {
	const { flag = FLAG_USER_PRESENT_AND_VERIFIED, signCount = 0 } = options;
	if (!Number.isInteger(flag) || flag < 0 || flag > 0xff) {
		throw new RangeError(`flag must be a byte, got ${flag}`);
	}
	if (!Number.isInteger(signCount) || signCount < 0 || signCount > 0xffffffff) {
		throw new RangeError(
			`signCount must be a 32-bit unsigned integer, got ${signCount}`,
		);
	}
	const rpId = options.rpId ?? browser.location.hostname;
	const data = new Uint8Array(37);
	data.set(sha256(new TextEncoder().encode(rpId)), 0);
	data[32] = flag;
	new DataView(data.buffer).setUint32(33, signCount);
	return fromBytes(data);
}
