import {
	InvalidFormatError,
	InvalidRangeError,
} from "../../primitives/errors/index.js";
import { assertBytes, assertUint } from "../codec.js";
import { from as fromSignature } from "../SignatureEnvelope/from.js";
import { KEY_TYPES } from "./constants.js";

/**
 * Create an authorization that lets an access key sign for an account
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @since 0.8.0
 * @param {import('./KeyAuthorizationType.js').KeyAuthorizationInput} authorization - Access key and its restrictions
 * @param {{ signature?: import('../SignatureEnvelope/SignatureEnvelopeType.js').SignatureEnvelopeInput }} [options] - Root key signature to attach
 * @returns {import('./KeyAuthorizationType.js').KeyAuthorizationType} Key authorization
 * @throws {InvalidFormatError} If the key type is unknown, or an access key signed
 * @throws {InvalidLengthError} If an address, selector or witness has the wrong size
 * @throws {InvalidRangeError} If an integer is out of range. An `expiry` or `period` of zero is: the network reads it as no restriction.
 * @example
 * ```javascript
 * import { KeyAuthorization } from '@tevm/voltaire/tempo';
 * const authorization = KeyAuthorization.from({
 *   address: accessKey,
 *   chainId: 4217n,
 *   expiry: 1798761600n,
 *   limits: [{ token, limit: 10_000_000n }],
 *   type: 'p256',
 * });
 * ```
 */
export function from(authorization, options = {}) {
	const { account, address, chainId, expiry, isAdmin, type, witness } =
		authorization;
	const { allowedCalls, limits } = authorization;
	if (!KEY_TYPES.includes(type)) throw invalid("type", type, "a key type");
	assertBytes(address, "key address", 20);
	assertUint(chainId, "key chainId", 64);
	if (expiry !== undefined) assertUint(expiry, "key expiry", 64, 1n);
	if (witness !== undefined) assertBytes(witness, "witness", 32);
	if (account !== undefined) assertBytes(account, "account", 20);
	limits?.forEach(assertLimit);
	allowedCalls?.forEach(assertScope);
	const signature = options.signature ?? authorization.signature;
	return {
		...(account && { account }),
		address,
		...(allowedCalls && { allowedCalls }),
		chainId,
		...(expiry !== undefined && { expiry }),
		...(isAdmin && { isAdmin: /** @type {const} */ (true) }),
		...(limits && { limits }),
		...(signature && { signature: toPrimitive(signature) }),
		type,
		...(witness && { witness }),
	};
}

/**
 * @param {string} name
 * @param {unknown} value
 * @param {string} expected
 */
function invalid(name, value, expected) {
	return new InvalidFormatError(`Invalid key authorization ${name}`, {
		code: -32602,
		value,
		expected,
		docsPath: "/tempo#error-handling",
	});
}

/** @param {import('./KeyAuthorizationType.js').TokenLimit} limit */
function assertLimit({ limit, period, token }) {
	assertBytes(token, "limit token", 20);
	assertUint(limit, "limit", 256);
	if (period !== undefined) assertUint(period, "limit period", 64, 1n);
}

/** @param {import('./KeyAuthorizationType.js').CallScope} scope */
function assertScope({ selectorRules, target }) {
	assertBytes(target, "call target", 20);
	if (selectorRules?.length === 0) throw emptyList("selectorRules");
	for (const { recipients, selector } of selectorRules ?? []) {
		assertBytes(selector, "selector", 4);
		if (recipients?.length === 0) throw emptyList("recipients");
		for (const recipient of recipients ?? []) {
			assertBytes(recipient, "recipient", 20);
		}
	}
}

/**
 * The network reads an empty list as "allow all", which is easy to mistake for
 * "allow none".
 *
 * @param {string} name
 */
function emptyList(name) {
	return new InvalidRangeError(
		`Invalid ${name}: an empty list allows everything. Omit it instead.`,
		{
			code: -32602,
			value: [],
			expected: "at least one entry",
			docsPath: "/tempo#error-handling",
		},
	);
}

/**
 * @param {import('../SignatureEnvelope/SignatureEnvelopeType.js').SignatureEnvelopeInput} value
 * @returns {import('../SignatureEnvelope/SignatureEnvelopeType.js').PrimitiveEnvelope}
 */
function toPrimitive(value) {
	const signature = fromSignature(value);
	if (signature.type === "keychain") {
		throw invalid("signature", signature.type, "a signature by the root key");
	}
	return signature;
}
