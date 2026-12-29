/**
 * @typedef {import('./AddressType.js').AddressType} AddressType
 */

/**
 * Factory for checking if an address is a contract (has deployed code).
 *
 * This requires RPC access to query the blockchain for code at the address.
 * Contracts have bytecode. EOAs (Externally Owned Accounts) have no code unless they
 * set an EIP-7702 delegation. The returned function resolves to true for a delegated EOA.
 *
 * @see https://voltaire.tevm.sh/primitives/address for Address documentation
 * @param {Object} deps - Dependencies
 * @param {(address: string) => Promise<string>} deps.eth_getCode - RPC method to get code at address.
 *   Should return hex-encoded bytecode or "0x" for EOAs.
 *   Signature matches standard JSON-RPC eth_getCode (address, block) but block defaults to "latest".
 * @returns {(address: AddressType) => Promise<boolean>} Function that resolves to true if the address has code
 * @throws {Error} If `eth_getCode` fails, the promise from the returned function rejects with the same error
 *
 * @example
 * ```typescript
 * import { Address } from '@tevm/voltaire/Address'
 * import { IsContract } from '@tevm/voltaire/Address/functional'
 *
 * // With a provider
 * const isContract = IsContract({
 *   eth_getCode: async (addr) => provider.request({
 *     method: 'eth_getCode',
 *     params: [addr, 'latest']
 *   })
 * })
 *
 * const usdcAddress = Address('0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48')
 * const isUsdcContract = await isContract(usdcAddress) // true
 *
 * const eoaAddress = Address('0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045')
 * const isEoaContract = await isContract(eoaAddress) // false when the account has no code
 * ```
 */
export function IsContract({ eth_getCode }) {
	/**
	 * Check if an address is a contract (has deployed bytecode).
	 *
	 * @param {AddressType} address - The address to check
	 * @returns {Promise<boolean>} True if the address has code (is a contract), false otherwise
	 *
	 * @example
	 * ```typescript
	 * const isUsdcContract = await isContract(usdcAddress) // true for contract
	 * const isEoaContract = await isContract(vitalikAddress) // false for EOA
	 * ```
	 */
	return async function isContract(address) {
		// Import toHex lazily to avoid circular deps
		const { toHex } = await import("./toHex.js");
		const hexAddress = toHex(address);

		const code = await eth_getCode(hexAddress);

		// EOAs return "0x" or empty string, contracts return their bytecode
		return code !== "0x" && code !== "" && code !== "0x0";
	};
}
