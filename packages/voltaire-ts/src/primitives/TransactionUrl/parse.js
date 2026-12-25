import * as Address from "../Address/internal-index.js";
import { from as bytesFrom } from "../Bytes/from.js";
import { normalizeDecimal } from "../Denomination/normalizeDecimal.js";
import { Hex } from "../Hex/index.js";
import { InvalidTransactionUrlError } from "./errors.js";

/**
 * Parse chain ID suffix after `@` in an ERC-681 URL
 * @param {string} chainIdStr
 * @param {string} url
 * @returns {bigint}
 */
function parseChainId(chainIdStr, url) {
	try {
		const chainId = BigInt(chainIdStr);
		if (chainId < 0n) {
			throw new InvalidTransactionUrlError("Chain ID must be non-negative", {
				chainId: chainIdStr,
				url,
			});
		}
		return chainId;
	} catch (error) {
		if (error instanceof InvalidTransactionUrlError) {
			throw error;
		}
		throw new InvalidTransactionUrlError("Invalid chain ID", {
			chainId: chainIdStr,
			url,
		});
	}
}

/**
 * Split ERC-681 path body into address, chainId, functionName, and queryString
 * @param {string} remaining
 * @param {string} url
 */
function splitUrlParts(remaining, url) {
	let addressPart = remaining;
	let chainId;
	let functionName;
	let queryString;

	const queryIndex = remaining.indexOf("?");
	if (queryIndex !== -1) {
		queryString = remaining.slice(queryIndex + 1);
		addressPart = remaining.slice(0, queryIndex);
	}

	const functionIndex = addressPart.indexOf("/");
	if (functionIndex !== -1) {
		functionName = decodeURIComponent(addressPart.slice(functionIndex + 1));
		addressPart = addressPart.slice(0, functionIndex);
	}

	const chainIndex = addressPart.indexOf("@");
	if (chainIndex !== -1) {
		chainId = parseChainId(addressPart.slice(chainIndex + 1), url);
		addressPart = addressPart.slice(0, chainIndex);
	}

	return { addressPart, chainId, functionName, queryString };
}

/**
 * Parse ERC-681 transaction URL
 *
 * Format: ethereum:<address>[@<chainId>][/<function>][?<params>]
 *
 * Examples:
 * - ethereum:0x1234...
 * - ethereum:0x1234@1
 * - ethereum:0x1234@1?value=1000000000000000000
 * - ethereum:0x1234/transfer?address=0x5678&uint256=100
 *
 * Query parameters:
 * - value: wei amount (decimal or hex with 0x)
 * - gas: gas limit
 * - gasPrice: gas price in wei
 * - data: hex-encoded calldata (0x...)
 *
 * Every key can occur once. URLs that pass two arguments of the same ABI type,
 * such as `/transferFrom?address=...&address=...`, are not supported and throw.
 *
 * @see https://eips.ethereum.org/EIPS/eip-681
 * @param {string} url - ERC-681 URL
 * @returns {import('./TransactionUrlType.js').ParsedTransactionUrl}
 * @throws {InvalidTransactionUrlError} if URL is malformed or repeats a key
 *
 * @example
 * ```javascript
 * import { parse } from './primitives/TransactionUrl/parse.js';
 *
 * const parsed = parse('ethereum:0x1234...@1?value=1000000000000000000');
 * // { target: AddressType, chainId: 1n, value: 1000000000000000000n }
 * ```
 */
export function parse(url) {
	if (!url.startsWith("ethereum:")) {
		throw new InvalidTransactionUrlError(
			"Invalid URL scheme, expected 'ethereum:'",
			{ url, scheme: url.split(":")[0] },
		);
	}

	const { addressPart, chainId, functionName, queryString } = splitUrlParts(
		url.slice(9).replace(/^pay-/, ""),
		url,
	);

	let target;
	try {
		target = Address.from(addressPart);
	} catch (error) {
		throw new InvalidTransactionUrlError("Invalid Ethereum address", {
			address: addressPart,
			url,
			error: error instanceof Error ? error.message : String(error),
		});
	}

	const queryParams = queryString ? parseQueryString(queryString, url) : {};
	/** @type {import('./TransactionUrlType.js').ParsedTransactionUrl} */
	const result = {
		target,
		...(chainId !== undefined ? { chainId } : {}),
		...(functionName !== undefined ? { functionName } : {}),
		...(queryParams.value !== undefined ? { value: queryParams.value } : {}),
		...(queryParams.gas !== undefined ? { gas: queryParams.gas } : {}),
		...(queryParams.gasPrice !== undefined
			? { gasPrice: queryParams.gasPrice }
			: {}),
		...(queryParams.data !== undefined ? { data: queryParams.data } : {}),
		...(queryParams.functionParams !== undefined
			? { functionParams: queryParams.functionParams }
			: {}),
	};

	return result;
}

/**
 * Parse query string parameters
 *
 * @param {string} queryString - Query string without leading '?'
 * @param {string} url - Original URL (for error context)
 * @returns {{
 *   value?: bigint,
 *   gas?: bigint,
 *   gasPrice?: bigint,
 *   data?: import('../Bytes/BytesType.js').BytesType,
 *   functionParams?: Record<string, string>
 * }}
 */
// biome-ignore lint/complexity/noExcessiveCognitiveComplexity: Query parameter parsing requires handling multiple parameter types
function parseQueryString(queryString, url) {
	/** @type {Record<string, string>} */
	const functionParams = {};

	/** @type {{
	 *   value?: bigint,
	 *   gas?: bigint,
	 *   gasPrice?: bigint,
	 *   data?: import('../Bytes/BytesType.js').BytesType,
	 *   functionParams?: Record<string, string>
	 * }} */
	const result = {};

	/** @type {Set<string>} */
	const seen = new Set();
	const pairs = queryString.split("&");

	for (const pair of pairs) {
		const eqIndex = pair.indexOf("=");
		if (eqIndex === -1) {
			continue; // Skip malformed pairs
		}

		const key = decodeURIComponent(pair.slice(0, eqIndex));
		const value = decodeURIComponent(pair.slice(eqIndex + 1));

		// The result holds one value per key. Keeping either one would describe a
		// different transaction.
		const name = key === "gasLimit" ? "gas" : key;
		if (seen.has(name)) {
			throw new InvalidTransactionUrlError(`Repeated ${key} parameter`, {
				key,
				value,
				url,
			});
		}
		seen.add(name);

		// Handle standard parameters
		if (
			key === "value" ||
			key === "gas" ||
			key === "gasLimit" ||
			key === "gasPrice"
		) {
			try {
				result[key === "gasLimit" ? "gas" : key] = parseBigIntParam(value);
			} catch {
				throw new InvalidTransactionUrlError(`Invalid ${key} parameter`, {
					key,
					value,
					url,
				});
			}
		} else if (key === "data") {
			// Parse hex data
			try {
				const hexValue = Hex.from(value);
				/** @type {*} */ (result).data = bytesFrom(Hex.toBytes(hexValue));
			} catch (error) {
				throw new InvalidTransactionUrlError("Invalid data parameter", {
					key,
					value,
					url,
					error: error instanceof Error ? error.message : String(error),
				});
			}
		} else {
			// Function parameters
			functionParams[key] = value;
		}
	}

	if (Object.keys(functionParams).length > 0) {
		result.functionParams = functionParams;
	}

	return result;
}

/**
 * Parse a numeric parameter: decimal, hex with 0x prefix, or the scientific
 * notation of ERC-681 (`2.014e18`). Non-integer results throw.
 *
 * @param {string} value - Numeric string
 * @returns {bigint}
 */
function parseBigIntParam(value) {
	return BigInt(normalizeDecimal(value));
}
