import { encodeUint } from "../codec.js";
import { KEY_TYPES } from "./constants.js";
import { from } from "./from.js";

/** @typedef {import('../../primitives/Rlp/RlpType.js').Encodable} Encodable */

/**
 * @param {import('./KeyAuthorizationType.js').KeyAuthorizationInput} authorization
 * @returns {Encodable[]} RLP fields of the authorization, without its signature
 */
export function encodeFields(authorization) {
	const { account, address, allowedCalls, chainId, expiry, ...rest } =
		from(authorization);
	/** @type {(Encodable | undefined)[]} */
	const optional = [
		expiry === undefined ? undefined : encodeUint(expiry),
		rest.limits?.map(encodeLimit),
		allowedCalls?.map(encodeScope),
		rest.witness,
		rest.isAdmin ? Uint8Array.of(1) : undefined,
		account,
	];
	while (optional.length > 0 && !optional[optional.length - 1]) optional.pop();
	return [
		encodeUint(chainId),
		encodeUint(BigInt(KEY_TYPES.indexOf(rest.type))),
		address,
		// The empty string means "not set". An empty list would mean "allow none".
		...optional.map((field) => field ?? new Uint8Array(0)),
	];
}

/**
 * @param {import('./KeyAuthorizationType.js').TokenLimit} limit
 * @returns {Encodable[]}
 */
function encodeLimit({ limit, period, token }) {
	const fields = [token, encodeUint(limit)];
	return period ? [...fields, encodeUint(period)] : fields;
}

/**
 * @param {import('./KeyAuthorizationType.js').CallScope} scope
 * @returns {Encodable[]}
 */
function encodeScope({ selectorRules = [], target }) {
	return [
		target,
		selectorRules.map(({ recipients = [], selector }) => [
			selector,
			[...recipients],
		]),
	];
}
