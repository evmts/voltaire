import { encode as encodeRlp } from "../../primitives/Rlp/encode.js";
import {
	encodeAccessList,
	encodeSignatureScalar,
} from "../../primitives/Transaction/utils.js";
import { encodeList } from "../AuthorizationTempo/encodeList.js";
import { concatBytes, encodeUint } from "../codec.js";
import { encodeTuple } from "../KeyAuthorization/encodeTuple.js";
import { serialize as serializeSignature } from "../SignatureEnvelope/serialize.js";
import { FEE_PAYER_MARKER, FEE_PAYER_TYPE, TYPE } from "./constants.js";

/** @typedef {import('./TxEnvelopeTempoType.js').TxEnvelopeTempoType} TxEnvelopeTempoType */

/**
 * @param {TxEnvelopeTempoType} envelope
 * @param {import('../../primitives/Address/AddressType.js').AddressType} [sender] Writes the fee payer format, which names the sender where the fee payer signature goes
 * @returns {Uint8Array}
 */
export function encode(envelope, sender) {
	const { feePayerSignature, feeToken, keyAuthorization, signature } = envelope;
	// The sender leaves the choice of token to the fee payer.
	const omitFeeToken = !sender && feePayerSignature === null;
	return concatBytes(
		Uint8Array.of(sender ? FEE_PAYER_TYPE : TYPE),
		encodeRlp([
			encodeUint(envelope.chainId),
			encodeUint(envelope.maxPriorityFeePerGas),
			encodeUint(envelope.maxFeePerGas),
			encodeUint(envelope.gasLimit),
			envelope.calls.map(({ data, to, value }) => [
				to ?? new Uint8Array(0),
				encodeUint(value),
				data ?? new Uint8Array(0),
			]),
			encodeAccessList(envelope.accessList),
			encodeUint(envelope.nonceKey),
			encodeUint(envelope.nonce),
			encodeUint(envelope.validBefore),
			encodeUint(envelope.validAfter),
			omitFeeToken || !feeToken ? new Uint8Array(0) : feeToken,
			sender ?? encodeFeePayerSignature(feePayerSignature),
			encodeList(envelope.authorizationList),
			...(keyAuthorization ? [encodeTuple(keyAuthorization)] : []),
			...(signature ? [serializeSignature(signature)] : []),
		]),
	);
}

/** @param {TxEnvelopeTempoType["feePayerSignature"]} signature */
function encodeFeePayerSignature(signature) {
	if (signature === undefined) return new Uint8Array(0);
	if (signature === null) return Uint8Array.of(FEE_PAYER_MARKER);
	return [
		encodeUint(BigInt(signature.v % 27)),
		encodeSignatureScalar(signature.r),
		encodeSignatureScalar(signature.s),
	];
}
