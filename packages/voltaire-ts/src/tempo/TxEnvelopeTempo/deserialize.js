import { DecodingError } from "../../primitives/errors/index.js";
import { decode } from "../../primitives/Rlp/decode.js";
import {
	decodeAccessList,
	decodeBytesField,
	decodeListField,
	decodeSignatureScalar,
	decodeUint,
	decodeYParity,
} from "../../primitives/Transaction/utils.js";
import { decodeList } from "../AuthorizationTempo/decodeList.js";
import { assertCanonical } from "../assertCanonical.js";
import { assertBytes, decodeAddressField, isAbsent } from "../codec.js";
import { decodeTuple } from "../KeyAuthorization/decodeTuple.js";
import { deserialize as deserializeSignature } from "../SignatureEnvelope/deserialize.js";
import { FEE_PAYER_MARKER, FEE_PAYER_TYPE, TYPE } from "./constants.js";
import { encode } from "./encode.js";
import { from } from "./from.js";
import { getSender } from "./getSender.js";

/** @typedef {import('../../primitives/Rlp/RlpType.js').BrandedRlp} BrandedRlp */
/** @typedef {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoInput} TxEnvelopeTempoInput */

const BASE_FIELDS = 13;

/**
 * Decode a transaction
 *
 * Reads the network format (`0x76`) and the fee payer format (`0x78`). For the
 * second, the result has `from` set and `feePayerSignature: null`, and `from`
 * must be the account that the signature names. A fee payer can rely on `from`
 * only as far as on `getSender`: this function does not verify P256, WebAuthn
 * and access key signatures.
 *
 * @see https://voltaire.tevm.sh/tempo for Tempo documentation
 * @see https://tempo.com/docs/protocol/transactions/spec-tempo-transaction/
 * @since 0.8.0
 * @param {Uint8Array} bytes - Encoded transaction
 * @returns {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoType} Transaction
 * @throws {DecodingError} If a field is malformed, the signature type is unsupported, or the encoding is not canonical
 * @throws {RlpDecodingError} If the input is not RLP
 * @throws {InvalidTxEnvelopeError} If two fields contradict each other
 * @throws {InvalidSignatureError} If secp256k1 recovery fails in the fee payer format
 * @throws {InvalidRangeError} If an integer is out of range
 * @example
 * ```javascript
 * import { TxEnvelopeTempo } from '@tevm/voltaire/tempo';
 * const envelope = TxEnvelopeTempo.deserialize(raw);
 * ```
 */
export function deserialize(bytes) {
	assertBytes(bytes, "transaction");
	if (bytes[0] !== TYPE && bytes[0] !== FEE_PAYER_TYPE) {
		throw invalid(`unknown type byte ${bytes[0]}`);
	}
	const fields = decodeListField(decode(bytes.slice(1)).data, "transaction");
	const hasKeyAuthorization = fields[BASE_FIELDS]?.type === "list";
	const signature = fields[BASE_FIELDS + (hasKeyAuthorization ? 1 : 0)];
	const expected =
		BASE_FIELDS + (hasKeyAuthorization ? 1 : 0) + (signature ? 1 : 0);
	if (fields.length !== expected) {
		throw invalid(`expected ${expected} fields, got ${fields.length}`);
	}
	const isFeePayerFormat = bytes[0] === FEE_PAYER_TYPE;
	const envelope = from({
		...decodeBaseFields(fields),
		...(isFeePayerFormat
			? {
					feePayerSignature: null,
					from: decodeAddressField(fields[11], "sender"),
				}
			: decodeFeePayerSignature(fields[11])),
		...(hasKeyAuthorization && {
			keyAuthorization: decodeSigned(fields[BASE_FIELDS]),
		}),
		...(signature && {
			signature: deserializeSignature(decodeBytesField(signature, "signature")),
		}),
	});
	if (isFeePayerFormat && signature) assertSender(envelope);
	assertCanonical(
		bytes,
		encode(envelope, isFeePayerFormat ? envelope.from : undefined),
		"transaction",
	);
	return envelope;
}

/**
 * The signature does not cover the sender field, so anyone can change it.
 *
 * @param {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoType} envelope
 */
function assertSender(envelope) {
	const signer = getSender(envelope);
	if (!envelope.from?.every((byte, index) => byte === signer[index])) {
		throw invalid("the sender did not make the signature");
	}
}

/** @param {string} reason */
function invalid(reason) {
	return new DecodingError(`Invalid Tempo transaction: ${reason}`, {
		code: -32602,
		docsPath: "/tempo#error-handling",
	});
}

/**
 * @param {BrandedRlp[]} fields
 * @returns {TxEnvelopeTempoInput}
 */
function decodeBaseFields(fields) {
	const [chainId, tip, feeCap, gas, calls, accessList, nonceKey, nonce] =
		fields;
	const [validBefore, validAfter, feeToken] = fields.slice(8);
	return {
		accessList: decodeAccessList(decodeListField(accessList, "accessList")),
		authorizationList: decodeList(fields[12]),
		calls: decodeListField(calls, "calls").map(decodeCall),
		chainId: decodeUint(chainId, 8, "chainId"),
		gasLimit: decodeUint(gas, 8, "gasLimit"),
		maxFeePerGas: decodeUint(feeCap, 16, "maxFeePerGas"),
		maxPriorityFeePerGas: decodeUint(tip, 16, "maxPriorityFeePerGas"),
		nonce: decodeUint(nonce, 8, "nonce"),
		nonceKey: decodeUint(nonceKey, 32, "nonceKey"),
		...(!isAbsent(feeToken) && {
			feeToken: decodeAddressField(feeToken, "feeToken"),
		}),
		...(!isAbsent(validAfter) && {
			validAfter: decodeUint(validAfter, 8, "validAfter"),
		}),
		...(!isAbsent(validBefore) && {
			validBefore: decodeUint(validBefore, 8, "validBefore"),
		}),
	};
}

/**
 * @param {BrandedRlp} field
 * @returns {import('./TxEnvelopeTempoType.js').Call}
 */
function decodeCall(field) {
	const [to, value, data, extra] = decodeListField(field, "call");
	if (extra) throw invalid("a call has more than 3 fields");
	return {
		...(!isAbsent(to) && { to: decodeAddressField(to, "call to") }),
		value: decodeUint(value, 32, "call value"),
		data: decodeBytesField(data, "call data"),
	};
}

/**
 * @param {BrandedRlp | undefined} field
 * @returns {Pick<TxEnvelopeTempoInput, "feePayerSignature">}
 */
function decodeFeePayerSignature(field) {
	if (isAbsent(field)) return {};
	if (field?.type === "bytes") {
		if (field.value.length === 1 && field.value[0] === FEE_PAYER_MARKER) {
			return { feePayerSignature: null };
		}
		throw invalid("feePayerSignature is not a list");
	}
	const [yParity, r, s, extra] = decodeListField(field, "feePayerSignature");
	if (extra) throw invalid("feePayerSignature has more than 3 fields");
	const scalar = (
		/** @type {BrandedRlp | undefined} */ value,
		/** @type {string} */ name,
	) =>
		/** @type {import('../../primitives/Hash/HashType.js').HashType} */ (
			decodeSignatureScalar(decodeBytesField(value, name))
		);
	return {
		feePayerSignature: {
			r: scalar(r, "fee payer r"),
			s: scalar(s, "fee payer s"),
			v: decodeYParity(yParity) + 27,
		},
	};
}

/** @param {BrandedRlp | undefined} field */
function decodeSigned(field) {
	const { signature, ...authorization } = decodeTuple(field);
	if (!signature) throw invalid("keyAuthorization has no signature");
	return { ...authorization, signature };
}
