import type { AddressType } from "../../primitives/Address/AddressType.js";
import type { HashType } from "../../primitives/Hash/HashType.js";
import type {
	PrimitiveEnvelope,
	SignatureEnvelopeInput,
} from "../SignatureEnvelope/SignatureEnvelopeType.js";

/** Amount of one token that an access key may spend. */
export type TokenLimit = {
	limit: bigint;
	/** Seconds after which the limit resets. Omit for a limit that never resets. */
	period?: bigint | undefined;
	token: AddressType;
};

/** Function that an access key may call. */
export type SelectorRule = {
	/** Allowed first arguments, such as a transfer's recipient. Omit to allow all. */
	recipients?: readonly AddressType[] | undefined;
	/** 4-byte function selector. */
	selector: Uint8Array;
};

/** Contract that an access key may call. */
export type CallScope = {
	/** Allowed functions. Omit to allow all. */
	selectorRules?: readonly SelectorRule[] | undefined;
	target: AddressType;
};

/** Permission for an access key to sign for an account. */
export type KeyAuthorizationType = {
	/** Account that the authorization is bound to. */
	account?: AddressType;
	/** Address of the access key. */
	address: AddressType;
	/** Contracts the key may call. Omit to allow all; an empty list allows none. */
	allowedCalls?: readonly CallScope[];
	chainId: bigint;
	/** Unix time in seconds when the key expires. Omit for a key that never does. */
	expiry?: bigint;
	/** Whether the key may authorize and revoke other keys. */
	isAdmin?: true;
	/** Spending limits. Omit for no limit; an empty list allows no spending. */
	limits?: readonly TokenLimit[];
	/** Signature by the account's root key. */
	signature?: PrimitiveEnvelope;
	/** Kind of access key. */
	type: PrimitiveEnvelope["type"];
	/** 32 bytes that the application chooses. */
	witness?: HashType;
};

export type SignedKeyAuthorization = KeyAuthorizationType & {
	signature: PrimitiveEnvelope;
};

export type KeyAuthorizationInput = Omit<
	KeyAuthorizationType,
	"isAdmin" | "signature"
> & {
	isAdmin?: boolean | undefined;
	signature?: SignatureEnvelopeInput | undefined;
};
