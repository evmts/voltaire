import type { AddressType } from "../../primitives/Address/AddressType.js";
import type {
	SignatureEnvelopeInput,
	SignatureEnvelopeType,
} from "../SignatureEnvelope/SignatureEnvelopeType.js";

/** EIP-7702 delegation that any Tempo signature type can sign. */
export type AuthorizationTempoType = {
	/** Contract whose code the account adopts. */
	address: AddressType;
	/** Chain the authorization is valid on. Zero means every chain. */
	chainId: bigint;
	/** Nonce of the authorizing account. */
	nonce: bigint;
	signature?: SignatureEnvelopeType;
};

export type SignedAuthorizationTempo = AuthorizationTempoType & {
	signature: SignatureEnvelopeType;
};

export type AuthorizationTempoInput = Omit<
	AuthorizationTempoType,
	"signature"
> & { signature?: SignatureEnvelopeInput | undefined };
