// JSON shapes that Tempo nodes return. Integers are hex quantities.

type HexString = `0x${string}`;

type PrimitiveSignatureRpc =
	| {
			type: "secp256k1";
			r: HexString;
			s: HexString;
			v?: HexString;
			yParity: HexString;
	  }
	| {
			type: "p256";
			preHash: boolean;
			pubKeyX: HexString;
			pubKeyY: HexString;
			r: HexString;
			s: HexString;
	  }
	| {
			type: "webAuthn";
			pubKeyX: HexString;
			pubKeyY: HexString;
			r: HexString;
			s: HexString;
			/** `authenticatorData || clientDataJSON` */
			webauthnData: HexString;
	  };

/** Signature in a JSON-RPC transaction. */
export type SignatureEnvelopeRpc =
	| PrimitiveSignatureRpc
	| {
			keyId?: HexString;
			signature: PrimitiveSignatureRpc;
			userAddress: HexString;
			version?: "v1" | "v2";
	  };

/** Authorization in a JSON-RPC transaction. */
export type AuthorizationTempoRpc = {
	address: HexString;
	chainId: HexString;
	nonce: HexString;
	signature: SignatureEnvelopeRpc;
};

/** Access key authorization in a JSON-RPC transaction. */
export type KeyAuthorizationRpc = {
	account?: HexString | null;
	allowedCalls?:
		| readonly {
				selectorRules?: readonly {
					recipients?: readonly HexString[];
					selector: HexString;
				}[];
				target: HexString;
		  }[]
		| null;
	chainId: HexString;
	expiry: HexString | null;
	isAdmin?: boolean;
	keyId: HexString;
	keyType: "secp256k1" | "p256" | "webAuthn";
	limits:
		| readonly { limit: HexString; period?: HexString; token: HexString }[]
		| null;
	signature: PrimitiveSignatureRpc;
	witness?: HexString | null;
};

/** Transaction as Tempo's JSON-RPC methods return it. */
export type TxEnvelopeTempoRpc = {
	type: "0x76";
	aaAuthorizationList: readonly AuthorizationTempoRpc[];
	accessList: readonly {
		address: HexString;
		storageKeys: readonly HexString[];
	}[];
	calls: readonly {
		input: HexString;
		to: HexString | null;
		value: HexString;
	}[];
	chainId: HexString;
	feePayerSignature: {
		r: HexString;
		s: HexString;
		v?: HexString;
		yParity: HexString;
	} | null;
	feeToken: HexString | null;
	gas: HexString;
	keyAuthorization: KeyAuthorizationRpc | null;
	maxFeePerGas: HexString;
	maxPriorityFeePerGas: HexString;
	nonce: HexString;
	nonceKey: HexString;
	signature: SignatureEnvelopeRpc;
	validAfter: HexString | null;
	validBefore: HexString | null;
};
