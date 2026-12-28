import { PER_AUTH_BASE_COST, PER_EMPTY_ACCOUNT_COST } from "./constants.js";

/**
 * Calculate gas cost for authorization list
 *
 * @see https://voltaire.tevm.sh/primitives/authorization for Authorization documentation
 * @param {import("./AuthorizationType.js").AuthorizationType[]} authList - Authorization list
 * @param {number} emptyAccounts - Number of empty accounts being authorized
 * @returns {bigint} Total gas cost
 * @throws {RangeError} If emptyAccounts is not an integer
 *
 * @example
 * ```javascript
 * import * as Authorization from './primitives/Authorization/index.js';
 * const gas = Authorization.calculateGasCost([auth1, auth2], 1);
 * // 2 * PER_AUTH_BASE_COST + 1 * PER_EMPTY_ACCOUNT_COST = 50000n
 * ```
 */
export function calculateGasCost(authList, emptyAccounts) {
	const authCost = BigInt(authList.length) * PER_AUTH_BASE_COST;
	const emptyCost = BigInt(emptyAccounts) * PER_EMPTY_ACCOUNT_COST;
	return authCost + emptyCost;
}
