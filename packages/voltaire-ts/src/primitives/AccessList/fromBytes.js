import { InvalidFormatError, InvalidLengthError } from "../errors/index.js";
import { decode } from "../Rlp/decode.js";

/**
 * Parse a single RLP-decoded [address, storageKeys] entry
 * @param {import('../Rlp/RlpType.js').BrandedRlp} itemData
 */
function parseAccessListItem(itemData) {
	if (itemData.type !== "list" || itemData.value.length !== 2) {
		throw new InvalidFormatError(
			"Invalid access list item: expected [address, keys]",
			{
				code: "ACCESS_LIST_INVALID_ITEM_FORMAT",
				value: itemData,
				expected: "[address, storageKeys]",
				docsPath: "/primitives/access-list",
			},
		);
	}

	const [addressData, keysData] = itemData.value;
	if (addressData?.type !== "bytes" || addressData.value.length !== 20) {
		throw new InvalidLengthError("Invalid access list address", {
			code: "ACCESS_LIST_INVALID_ADDRESS_LENGTH",
			value: addressData?.value,
			expected: "20 bytes",
			context: {
				actualLength: addressData?.value?.length,
				type: addressData?.type,
			},
			docsPath: "/primitives/access-list",
		});
	}

	if (keysData?.type !== "list") {
		throw new InvalidFormatError("Invalid access list storage keys", {
			code: "ACCESS_LIST_KEYS_NOT_LIST",
			value: keysData?.type,
			expected: "list",
			docsPath: "/primitives/access-list",
		});
	}

	const storageKeys = [];
	for (const keyData of keysData.value) {
		if (keyData.type !== "bytes" || keyData.value.length !== 32) {
			throw new InvalidLengthError("Invalid storage key", {
				code: "ACCESS_LIST_INVALID_STORAGE_KEY_LENGTH",
				value: keyData.value,
				expected: "32 bytes",
				context: {
					actualLength: keyData.value?.length,
					type: keyData.type,
				},
				docsPath: "/primitives/access-list",
			});
		}
		storageKeys.push(keyData.value);
	}

	return { address: addressData.value, storageKeys };
}

/**
 * Decode RLP bytes to access list (EIP-2930)
 *
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @param {Uint8Array} bytes - RLP-encoded access list
 * @returns {import('./AccessListType.js').BrandedAccessList} Decoded access list
 * @throws {import('../Rlp/RlpError.js').RlpDecodingError} If bytes is not one complete, canonical RLP item
 * @throws {InvalidFormatError} If structure is invalid
 * @throws {InvalidLengthError} If an address is not a 20-byte string or a storage key is not a 32-byte string
 *
 * @example
 * ```typescript
 * import { AccessList } from './primitives/AccessList/index.js';
 * const list = AccessList.fromBytes(bytes);
 * ```
 */
export function fromBytes(bytes) {
	const decoded = decode(bytes);

	if (decoded.data.type !== "list") {
		throw new InvalidFormatError("Invalid access list: expected list", {
			code: "ACCESS_LIST_NOT_LIST",
			value: decoded.data.type,
			expected: "list",
			docsPath: "/primitives/access-list",
		});
	}

	/** @type {import('./AccessListType.js').BrandedAccessList} */
	const result = [];
	/** @type {any} */ const typedResult = result;
	for (const itemData of decoded.data.value) {
		typedResult.push(parseAccessListItem(itemData));
	}

	return result;
}
