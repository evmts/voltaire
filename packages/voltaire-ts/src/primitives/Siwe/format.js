import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import { ToChecksummed } from "../Address/toChecksummed.js";

const toChecksummed = ToChecksummed({ keccak256 });

/**
 * Format a SIWE message into a string for signing (EIP-4361)
 *
 * @see https://voltaire.tevm.sh/primitives/siwe for SIWE documentation
 * @since 0.0.0
 * @param {import('./SiweMessageType.js').SiweMessageType} message - Message to format
 * @returns {string} Formatted string according to EIP-4361 specification
 * @throws {never}
 * @example
 * ```javascript
 * import * as Siwe from './primitives/Siwe/index.js';
 * import * as Address from './primitives/Address/index.js';
 * const message = {
 *   domain: "example.com",
 *   address: Address.fromHex("0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"),
 *   uri: "https://example.com",
 *   version: "1",
 *   chainId: 1,
 *   nonce: "32891756",
 *   issuedAt: "2021-09-30T16:25:24Z",
 * };
 *
 * const text = Siwe.format(message);
 * ```
 */
export function format(message) {
	const lines = [];

	// Header: domain + address
	const origin = message.scheme
		? `${message.scheme}://${message.domain}`
		: message.domain;
	lines.push(`${origin} wants you to sign in with your Ethereum account:`);

	// EIP-4361 requires EIP-55 checksummed address
	const addressHex = toChecksummed(message.address);
	lines.push(addressHex);
	lines.push("");

	// EIP-4361: address LF LF [ statement LF ] LF "URI: "
	// The second line feed stays when the statement is absent.
	if (message.statement) {
		lines.push(message.statement);
	}
	lines.push("");

	// Required fields
	lines.push(`URI: ${message.uri}`);
	lines.push(`Version: ${message.version}`);
	lines.push(`Chain ID: ${message.chainId}`);
	lines.push(`Nonce: ${message.nonce}`);
	lines.push(`Issued At: ${message.issuedAt}`);

	// Optional fields
	if (message.expirationTime) {
		lines.push(`Expiration Time: ${message.expirationTime}`);
	}
	if (message.notBefore) {
		lines.push(`Not Before: ${message.notBefore}`);
	}
	if (message.requestId) {
		lines.push(`Request ID: ${message.requestId}`);
	}
	if (message.resources && message.resources.length > 0) {
		lines.push("Resources:");
		for (const resource of message.resources) {
			lines.push(`- ${resource}`);
		}
	}

	return lines.join("\n");
}
