/**
 * KeyAuthorization - access keys that sign for a Tempo account
 *
 * @see https://voltaire.tevm.sh/tempo
 * @module
 */
export { deserialize } from "./deserialize.js";
export { from } from "./from.js";
export { getSignPayload } from "./getSignPayload.js";
export type {
	CallScope,
	KeyAuthorizationInput,
	KeyAuthorizationType,
	SelectorRule,
	SignedKeyAuthorization,
	TokenLimit,
} from "./KeyAuthorizationType.js";
export { serialize } from "./serialize.js";
