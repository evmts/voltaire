// ERC-1167 creation (10B) + runtime prefix (10B) = first 20 bytes
const ERC3448_PREFIX = [
	0x3d, 0x60, 0x2d, 0x80, 0x60, 0x0a, 0x3d, 0x39, 0x81, 0xf3, 0x36, 0x3d, 0x3d,
	0x37, 0x3d, 0x3d, 0x3d, 0x36, 0x3d, 0x73,
];

// ERC-1167 runtime suffix (15 bytes at offset 40..54)
const ERC3448_SUFFIX = [
	0x5a, 0xf4, 0x3d, 0x82, 0x80, 0x3e, 0x90, 0x3d, 0x91, 0x60, 0x2b, 0x57, 0xfd,
	0x5b, 0xf3,
];

/**
 * Check if bytecode is valid ERC-3448 MetaProxy
 *
 * Validates:
 * - Minimum length (87 bytes: 55 proxy + 32 length)
 * - Creation code matches (10 bytes)
 * - Runtime code prefix matches (first 20 bytes)
 * - Runtime code suffix matches (last 15 bytes before metadata)
 * - Metadata length encoding is consistent (full uint256, no 32-bit overflow)
 *
 * @see https://eips.ethereum.org/EIPS/eip-3448
 * @param {Uint8Array} bytecode - Bytecode to validate
 * @returns {boolean} True if valid ERC-3448 MetaProxy
 */
export function isErc3448(bytecode) {
	if (bytecode.length < 87) return false;

	// Read full 32-byte big-endian uint256 metadata length to reject 32-bit wrap-around
	let metadataLength = 0n;
	for (let i = 0; i < 32; i++) {
		metadataLength =
			(metadataLength << 8n) | BigInt(bytecode[bytecode.length - 32 + i] ?? 0);
	}
	if (BigInt(bytecode.length) !== 87n + metadataLength) return false;

	for (let i = 0; i < ERC3448_PREFIX.length; i++) {
		if (bytecode[i] !== ERC3448_PREFIX[i]) return false;
	}
	for (let i = 0; i < ERC3448_SUFFIX.length; i++) {
		if (bytecode[40 + i] !== ERC3448_SUFFIX[i]) return false;
	}
	return true;
}
