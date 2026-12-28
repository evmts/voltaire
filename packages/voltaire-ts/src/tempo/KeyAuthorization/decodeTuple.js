import { DecodingError } from "../../primitives/errors/index.js";
import {
	decodeBytesField,
	decodeListField,
	decodeUint,
} from "../../primitives/Transaction/utils.js";
import { decodeAddressField, decodeFixed, isAbsent } from "../codec.js";
import { deserialize } from "../SignatureEnvelope/deserialize.js";
import { KEY_TYPES } from "./constants.js";
import { from } from "./from.js";

/** @typedef {import('../../primitives/Rlp/RlpType.js').BrandedRlp} BrandedRlp */

/**
 * @param {BrandedRlp | undefined} field
 * @returns {import('./KeyAuthorizationType.js').KeyAuthorizationType}
 * @throws {DecodingError} If the field is not a key authorization
 */
export function decodeTuple(field) {
	const [authorization, signature, extra] = decodeListField(
		field,
		"key authorization",
	);
	const fields = decodeListField(authorization, "key authorization fields");
	if (extra || fields.length < 3 || fields.length > 9) {
		throw invalid("wrong number of fields");
	}
	const [chainId, type, address, ...optional] = fields;
	const [expiry, limits, calls, witness, isAdmin, account] = optional;
	const keyType = KEY_TYPES[Number(decodeUint(type, 1, "key type"))];
	if (!keyType) throw invalid("unsupported key type");
	if (!isAbsent(isAdmin) && decodeUint(isAdmin, 8, "isAdmin") !== 1n) {
		throw invalid("isAdmin is not 1");
	}
	return from({
		address: decodeAddressField(address, "key address"),
		chainId: decodeUint(chainId, 8, "key chainId"),
		type: keyType,
		...(!isAbsent(expiry) && { expiry: decodeUint(expiry, 8, "expiry") }),
		...(!isAbsent(limits) && {
			limits: decodeListField(limits, "limits").map(decodeLimit),
		}),
		...(!isAbsent(calls) && {
			allowedCalls: decodeListField(calls, "allowedCalls").map(decodeScope),
		}),
		...(!isAbsent(witness) && {
			witness:
				/** @type {import('../../primitives/Hash/HashType.js').HashType} */ (
					decodeFixed(witness, 32, "witness")
				),
		}),
		isAdmin: !isAbsent(isAdmin),
		...(!isAbsent(account) && {
			account: decodeAddressField(account, "account"),
		}),
		...(signature && {
			signature: deserialize(decodeBytesField(signature, "key signature")),
		}),
	});
}

/** @param {string} reason */
function invalid(reason) {
	return new DecodingError(`Invalid key authorization: ${reason}`, {
		code: -32602,
		docsPath: "/tempo#error-handling",
	});
}

/** @param {BrandedRlp} field */
function decodeLimit(field) {
	const [token, limit, period, extra] = decodeListField(field, "limit");
	if (extra) throw invalid("a limit has more than 3 fields");
	return {
		limit: decodeUint(limit, 32, "limit"),
		token: decodeAddressField(token, "limit token"),
		...(!isAbsent(period) && { period: decodeUint(period, 8, "period") }),
	};
}

/** @param {BrandedRlp} field */
function decodeScope(field) {
	const [target, rules, extra] = decodeListField(field, "call scope");
	if (extra) throw invalid("a call scope has more than 2 fields");
	const selectorRules = decodeListField(rules, "selector rules").map(
		decodeRule,
	);
	return {
		target: decodeAddressField(target, "call target"),
		...(selectorRules.length > 0 && { selectorRules }),
	};
}

/** @param {BrandedRlp} field */
function decodeRule(field) {
	const [selector, list, extra] = decodeListField(field, "selector rule");
	if (extra) throw invalid("a selector rule has more than 2 fields");
	const recipients = decodeListField(list, "recipients").map((recipient) =>
		decodeAddressField(recipient, "recipient"),
	);
	return {
		selector: decodeFixed(selector, 4, "selector"),
		...(recipients.length > 0 && { recipients }),
	};
}
