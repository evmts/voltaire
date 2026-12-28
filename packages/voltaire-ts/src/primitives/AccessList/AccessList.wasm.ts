/**
 * WASM bindings for access-list primitive (EIP-2930)
 * Provides lightweight bindings to Zig implementation via WASM
 */

import * as loader from "../../wasm-loader/loader.js";
import type { AddressType as BrandedAddress } from "../Address/AddressType.js";
import type { HashType } from "../Hash/Hash.js";
import type { BrandedAccessList as AccessListType } from "./AccessListType.js";

type LoaderAccessList = Parameters<typeof loader.accessListGasCost>[0];

/**
 * Calculate total gas cost for access list
 * @param accessList - Access list to calculate cost for
 * @returns Gas cost as bigint
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If an address is not 20 bytes, a storage key is not 32 bytes, WASM memory cannot grow to fit the list, or the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @example
 * ```javascript
 * import { gasCostWasm } from './primitives/AccessList/AccessList.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const list = [{ address: new Uint8Array(20), storageKeys: [new Uint8Array(32)] }];
 * const cost = gasCostWasm(list); // 4300n (2400 for the address, 1900 for the key)
 * ```
 */
export function gasCostWasm(accessList: AccessListType): bigint {
	return loader.accessListGasCost(accessList as unknown as LoaderAccessList);
}

/**
 * Calculate gas savings from using access list
 * @param accessList - Access list to calculate savings for
 * @returns Gas savings as bigint
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If an address is not 20 bytes or a storage key is not 32 bytes
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @example
 * ```javascript
 * import { gasSavingsWasm } from './primitives/AccessList/AccessList.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const list = [{ address: new Uint8Array(20), storageKeys: [new Uint8Array(32)] }];
 * const savings = gasSavingsWasm(list); // 400n (200 for the address, 200 for the key)
 * ```
 */
export function gasSavingsWasm(accessList: AccessListType): bigint {
	return loader.accessListGasSavings(accessList as unknown as LoaderAccessList);
}

/**
 * Check if address is in access list
 * @param accessList - Access list to check
 * @param address - Address to look for
 * @returns True if address is in list
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If `address`, or a list address checked before a match, is not 20 bytes
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @example
 * ```javascript
 * import { includesAddressWasm } from './primitives/AccessList/AccessList.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const address = new Uint8Array(20).fill(0x11);
 * const list = [{ address, storageKeys: [] }];
 * includesAddressWasm(list, address); // true
 * includesAddressWasm(list, new Uint8Array(20)); // false
 * ```
 */
export function includesAddressWasm(
	accessList: AccessListType,
	address: BrandedAddress,
): boolean {
	return loader.accessListIncludesAddress(
		accessList as unknown as LoaderAccessList,
		address,
	);
}

/**
 * Check if storage key is in access list for address
 * @param accessList - Access list to check
 * @param address - Address to look for
 * @param storageKey - Storage key to look for
 * @returns True if storage key is in list for address
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If `address`, or a list address checked before a match, is not 20 bytes
 * @throws {Error} If `storageKey`, or a key of a matching entry checked before a match, is not 32 bytes
 * @see https://voltaire.tevm.sh/primitives/accesslist for AccessList documentation
 * @example
 * ```javascript
 * import { includesStorageKeyWasm } from './primitives/AccessList/AccessList.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const address = new Uint8Array(20).fill(0x11);
 * const key = new Uint8Array(32).fill(0x33);
 * const list = [{ address, storageKeys: [key] }];
 * includesStorageKeyWasm(list, address, key); // true
 * includesStorageKeyWasm(list, address, new Uint8Array(32)); // false
 * ```
 */
export function includesStorageKeyWasm(
	accessList: AccessListType,
	address: BrandedAddress,
	storageKey: HashType,
): boolean {
	return loader.accessListIncludesStorageKey(
		accessList as unknown as LoaderAccessList,
		address,
		storageKey,
	);
}
