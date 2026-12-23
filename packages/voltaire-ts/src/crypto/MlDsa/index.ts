import { keccak_256 } from "@noble/hashes/sha3.js";
import { ml_dsa44, ml_dsa65, ml_dsa87 } from "@noble/post-quantum/ml-dsa.js";

export type MlDsaLevel = "44" | "65" | "87";

export interface MlDsaKeyPair {
	readonly publicKey: Uint8Array;
	readonly secretKey: Uint8Array;
}

export interface MlDsaScheme {
	readonly level: MlDsaLevel;
	readonly publicKeyLength: number;
	readonly secretKeyLength: number;
	readonly signatureLength: number;
	readonly seedLength: 32;
	keygen(seed?: Uint8Array): MlDsaKeyPair;
	getPublicKey(secretKey: Uint8Array): Uint8Array;
	sign(
		message: Uint8Array,
		secretKey: Uint8Array,
		context?: Uint8Array,
		extraEntropy?: Uint8Array | false,
	): Uint8Array;
	verify(
		signature: Uint8Array,
		message: Uint8Array,
		publicKey: Uint8Array,
		context?: Uint8Array,
	): boolean;
	deriveAddress(publicKey: Uint8Array): `0x${string}`;
}

function bytesToHexAddress(bytes: Uint8Array): `0x${string}` {
	let hex = "0x";
	for (const byte of bytes) {
		hex += byte.toString(16).padStart(2, "0");
	}
	return hex as `0x${string}`;
}

interface MlDsaConfig {
	readonly level: MlDsaLevel;
	readonly impl: typeof ml_dsa44;
	readonly publicKeyLength: number;
	readonly secretKeyLength: number;
	readonly signatureLength: number;
}

function signMlDsa(
	cfg: MlDsaConfig,
	message: Uint8Array,
	secretKey: Uint8Array,
	context?: Uint8Array,
	extraEntropy?: Uint8Array | false,
): Uint8Array {
	if (secretKey.length !== cfg.secretKeyLength) {
		throw new RangeError(
			`ML-DSA-${cfg.level} secretKey must be ${cfg.secretKeyLength} bytes, got ${secretKey.length}`,
		);
	}
	if (context !== undefined && context.length > 255) {
		throw new RangeError(
			`ML-DSA context must be <= 255 bytes, got ${context.length}`,
		);
	}
	const opts: { context?: Uint8Array; extraEntropy?: Uint8Array | false } = {};
	if (context !== undefined && context.length > 0) opts.context = context;
	if (extraEntropy !== undefined) opts.extraEntropy = extraEntropy;
	return cfg.impl.sign(message, secretKey, opts);
}

function verifyMlDsa(
	cfg: MlDsaConfig,
	signature: Uint8Array,
	message: Uint8Array,
	publicKey: Uint8Array,
	context?: Uint8Array,
): boolean {
	if (
		signature.length !== cfg.signatureLength ||
		publicKey.length !== cfg.publicKeyLength
	) {
		return false;
	}
	if (context !== undefined && context.length > 255) {
		return false;
	}
	try {
		const opts: { context?: Uint8Array } = {};
		if (context !== undefined && context.length > 0) opts.context = context;
		return cfg.impl.verify(signature, message, publicKey, opts);
	} catch {
		return false;
	}
}

function createMlDsaScheme(
	level: MlDsaLevel,
	impl: typeof ml_dsa44,
	publicKeyLength: number,
	secretKeyLength: number,
	signatureLength: number,
): MlDsaScheme {
	const cfg: MlDsaConfig = {
		level,
		impl,
		publicKeyLength,
		secretKeyLength,
		signatureLength,
	};
	return {
		level,
		publicKeyLength,
		secretKeyLength,
		signatureLength,
		seedLength: 32,
		keygen(seed?: Uint8Array): MlDsaKeyPair {
			if (seed !== undefined && seed.length !== 32) {
				throw new RangeError(
					`ML-DSA-${level} seed must be 32 bytes, got ${seed.length}`,
				);
			}
			const kp = impl.keygen(seed);
			return { publicKey: kp.publicKey, secretKey: kp.secretKey };
		},
		getPublicKey(secretKey) {
			if (secretKey.length !== secretKeyLength)
				throw new RangeError("Invalid ML-DSA secret key length");
			return impl.getPublicKey(secretKey);
		},
		sign(message, secretKey, context, extraEntropy) {
			return signMlDsa(cfg, message, secretKey, context, extraEntropy);
		},
		verify(signature, message, publicKey, context) {
			return verifyMlDsa(cfg, signature, message, publicKey, context);
		},
		deriveAddress(publicKey: Uint8Array): `0x${string}` {
			if (publicKey.length !== publicKeyLength) {
				throw new RangeError(
					`ML-DSA-${level} publicKey must be ${publicKeyLength} bytes, got ${publicKey.length}`,
				);
			}
			const digest = keccak_256(publicKey);
			return bytesToHexAddress(digest.subarray(12, 32));
		},
	};
}

export const MlDsa44: MlDsaScheme = createMlDsaScheme(
	"44",
	ml_dsa44,
	1312,
	2560,
	2420,
);
export const MlDsa65: MlDsaScheme = createMlDsaScheme(
	"65",
	ml_dsa65,
	1952,
	4032,
	3309,
);
export const MlDsa87: MlDsaScheme = createMlDsaScheme(
	"87",
	ml_dsa87,
	2592,
	4896,
	4627,
);

export const MlDsa = {
	MlDsa44,
	MlDsa65,
	MlDsa87,
	forLevel(level: MlDsaLevel): MlDsaScheme {
		switch (level) {
			case "44":
				return MlDsa44;
			case "65":
				return MlDsa65;
			case "87":
				return MlDsa87;
		}
	},
} as const;
