import type { Secp256k1SignatureType } from "../../crypto/Secp256k1/SignatureType.js";
import type { BrandedAccessList } from "../../primitives/AccessList/AccessListType.js";
import type { AddressType } from "../../primitives/Address/AddressType.js";
import type {
	AuthorizationTempoInput,
	SignedAuthorizationTempo,
} from "../AuthorizationTempo/AuthorizationTempoType.js";
import type {
	KeyAuthorizationInput,
	SignedKeyAuthorization,
} from "../KeyAuthorization/KeyAuthorizationType.js";
import type {
	SignatureEnvelopeInput,
	SignatureEnvelopeType,
} from "../SignatureEnvelope/SignatureEnvelopeType.js";

/** One operation in a transaction. All of them succeed or none does. */
export type Call = {
	data?: Uint8Array | undefined;
	/** Contract or recipient. Omit to create a contract, in the first call only. */
	to?: AddressType | null | undefined;
	value?: bigint | undefined;
};

/** Tempo transaction, EIP-2718 type `0x76`. */
export type TxEnvelopeTempoType = {
	type: 0x76;
	accessList: BrandedAccessList;
	/** EIP-7702 delegations, signed by any Tempo key type. */
	authorizationList: readonly SignedAuthorizationTempo[];
	calls: readonly Call[];
	chainId: bigint;
	/**
	 * Signature of the account that pays the fee. `null` means that a fee payer
	 * will sign later. Omit it when the sender pays.
	 */
	feePayerSignature?: Secp256k1SignatureType | null;
	/** Token that pays the fee. */
	feeToken?: AddressType;
	/**
	 * Sender. The network reads it from the signature. This field is set after
	 * reading the fee payer format, which carries it. It matches the signature,
	 * but an access key signature only claims its account.
	 */
	from?: AddressType;
	gasLimit: bigint;
	/** Access key to authorize before this transaction runs. */
	keyAuthorization?: SignedKeyAuthorization;
	maxFeePerGas: bigint;
	maxPriorityFeePerGas: bigint;
	/** Position in the nonce sequence that `nonceKey` selects. */
	nonce: bigint;
	/** Nonce sequence. Transactions with different keys do not wait for each other. */
	nonceKey: bigint;
	signature?: SignatureEnvelopeType;
	/** First Unix time, in seconds, when the transaction may run. */
	validAfter?: bigint;
	/** Unix time, in seconds, when the transaction expires. */
	validBefore?: bigint;
};

export type SignedTxEnvelopeTempo = TxEnvelopeTempoType & {
	signature: SignatureEnvelopeType;
};

type Defaulted =
	| "accessList"
	| "gasLimit"
	| "maxFeePerGas"
	| "maxPriorityFeePerGas"
	| "nonce"
	| "nonceKey"
	| "type";

type Converted = "authorizationList" | "keyAuthorization" | "signature";

/** Fields that `TxEnvelopeTempo.from` accepts. Omitted integers are zero. */
export type TxEnvelopeTempoInput = Omit<
	TxEnvelopeTempoType,
	Defaulted | Converted
> &
	Partial<Pick<TxEnvelopeTempoType, Defaulted>> & {
		authorizationList?: readonly (AuthorizationTempoInput & {
			signature: SignatureEnvelopeInput;
		})[];
		keyAuthorization?: KeyAuthorizationInput & {
			signature: SignatureEnvelopeInput;
		};
		signature?: SignatureEnvelopeInput | undefined;
	};

export type FromOptions = {
	/** Fee payer signature to attach. */
	feePayerSignature?: Secp256k1SignatureType | null | undefined;
	/** Sender signature to attach. */
	signature?: SignatureEnvelopeInput | undefined;
};

export type SerializeOptions = {
	/**
	 * `feePayer` writes the form that a fee payer signs and that a fee payer
	 * service reads. It starts with `0x78` and names the sender.
	 */
	format?: "feePayer" | undefined;
	/** Sender, for the `feePayer` format. Defaults to the signer of the envelope. */
	sender?: AddressType | undefined;
};
