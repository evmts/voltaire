/**
 * WASM bindings for authorization primitive (EIP-7702)
 * Provides lightweight bindings to Zig implementation via WASM
 */

import * as loader from "../../wasm-loader/loader.js";
import type { AddressType as BrandedAddress } from "../Address/AddressType.js";
import type { HashType } from "../Hash/index.js";
import type { AuthorizationType } from "./AuthorizationType.js";
import {
	InvalidAddressError,
	InvalidChainIdError,
	InvalidSignatureComponentError,
	InvalidSignatureRangeError,
	InvalidYParityError,
	MalleableSignatureError,
} from "./errors.js";

// Helper to convert Uint8Array to bigint
function bytesToBigInt(bytes: Uint8Array): bigint {
	let result = 0n;
	for (const byte of bytes) {
		result = (result << 8n) | BigInt(byte);
	}
	return result;
}

function mapAuthorizationError(
	auth: AuthorizationType,
	message: string,
): Error | null {
	const lower = message.toLowerCase();

	if (lower.includes("chain")) {
		return new InvalidChainIdError(auth.chainId);
	}
	if (lower.includes("address")) {
		return new InvalidAddressError(auth.address);
	}
	if (lower.includes("yparity") || lower.includes("parity")) {
		return new InvalidYParityError(auth.yParity);
	}
	if (lower.includes("malleable")) {
		const sBigInt = bytesToBigInt(auth.s);
		return new MalleableSignatureError(sBigInt, 0n);
	}
	if (lower.includes("signature")) {
		const rBigInt = bytesToBigInt(auth.r);
		const sBigInt = bytesToBigInt(auth.s);
		if (rBigInt === 0n) {
			return new InvalidSignatureComponentError("r", rBigInt);
		}
		if (sBigInt === 0n) {
			return new InvalidSignatureComponentError("s", sBigInt);
		}
		return new InvalidSignatureRangeError(rBigInt, 0n);
	}

	return null;
}

/**
 * Validate authorization structure using WASM
 *
 * @param auth - Authorization to validate
 * @returns Nothing. The function returns normally when the authorization is valid
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {InvalidAddressError} If address is not 20 bytes
 * @throws {RangeError} If yParity is not an integer
 * @throws {Error} If the WASM module rejects the authorization. The error does not say which field is invalid
 * @see https://voltaire.tevm.sh/primitives/authorization for Authorization documentation
 * @example
 * ```typescript
 * import type { AuthorizationType } from './primitives/Authorization/AuthorizationType.js';
 * import { validateWasm } from './primitives/Authorization/Authorization.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * function isValid(auth: AuthorizationType): boolean {
 *   try {
 *     validateWasm(auth);
 *     return true;
 *   } catch {
 *     return false;
 *   }
 * }
 * ```
 */
export function validateWasm(auth: AuthorizationType): void {
	try {
		loader.authorizationValidate({
			chainId: auth.chainId,
			address: auth.address,
			nonce: auth.nonce,
			yParity: auth.yParity,
			r: bytesToBigInt(auth.r),
			s: bytesToBigInt(auth.s),
		});
	} catch (e) {
		const msg = e instanceof Error ? e.message : String(e);
		const mapped = mapAuthorizationError(auth, msg);
		if (mapped) {
			throw mapped;
		}
		throw e;
	}
}

/**
 * Calculate signing hash for authorization
 * @param chainId - Chain ID
 * @param address - Target address
 * @param nonce - Nonce
 * @returns Signing hash
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {Error} If address is not 20 bytes or the WASM call fails
 * @see https://voltaire.tevm.sh/primitives/authorization for Authorization documentation
 * @example
 * ```typescript
 * import * as Address from './primitives/Address/index.js';
 * import { signingHashWasm } from './primitives/Authorization/Authorization.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const address = Address.fromHex('0x5aaeb6053f3e94c9b9a09f33669435e7ef1beaed');
 * const hash = signingHashWasm(1n, address, 0n); // 32 bytes
 * ```
 */
export function signingHashWasm(
	chainId: bigint,
	address: BrandedAddress,
	nonce: bigint,
): HashType {
	return loader.authorizationSigningHash(chainId, address, nonce) as HashType;
}

/**
 * Recover authority (signer) from authorization
 * @param auth - Authorization to recover from
 * @returns Recovered authority address
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @throws {RangeError} If yParity is not an integer
 * @throws {Error} If address is not 20 bytes or the WASM module cannot recover the signer
 * @see https://voltaire.tevm.sh/primitives/authorization for Authorization documentation
 * @example
 * ```typescript
 * import type { AuthorizationType } from './primitives/Authorization/AuthorizationType.js';
 * import { authorityWasm } from './primitives/Authorization/Authorization.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * function recoverSigner(auth: AuthorizationType) {
 *   return authorityWasm(auth); // 20-byte address
 * }
 * ```
 */
export function authorityWasm(auth: AuthorizationType): BrandedAddress {
	return loader.authorizationAuthority({
		chainId: auth.chainId,
		address: auth.address,
		nonce: auth.nonce,
		yParity: auth.yParity,
		r: bytesToBigInt(auth.r),
		s: bytesToBigInt(auth.s),
	}) as BrandedAddress;
}

/**
 * Calculate gas cost for authorization list
 * @param authCount - Number of authorizations
 * @param emptyAccounts - Number of empty accounts
 * @returns Gas cost as bigint
 * @throws {WasmNotInitializedError} If the WASM module is not loaded
 * @see https://voltaire.tevm.sh/primitives/authorization for Authorization documentation
 * @example
 * ```javascript
 * import { gasCostWasm } from './primitives/Authorization/Authorization.wasm.js';
 * import { loadWasm } from './wasm-loader/loader.js';
 * await loadWasm();
 * const gas = gasCostWasm(1, 1); // 37500n (12500 per authorization, 25000 per empty account)
 * ```
 */
export function gasCostWasm(authCount: number, emptyAccounts: number): bigint {
	return loader.authorizationGasCost(authCount, emptyAccounts);
}
