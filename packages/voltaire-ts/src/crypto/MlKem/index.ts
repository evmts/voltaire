import {
	ml_kem512,
	ml_kem768,
	ml_kem1024,
} from "@noble/post-quantum/ml-kem.js";

export type MlKemLevel = "512" | "768" | "1024";

export interface MlKemKeyPair {
	readonly publicKey: Uint8Array;
	readonly secretKey: Uint8Array;
}

export interface MlKemEncapsulation {
	readonly cipherText: Uint8Array;
	readonly sharedSecret: Uint8Array;
}

export interface MlKemScheme {
	readonly level: MlKemLevel;
	readonly publicKeyLength: number;
	readonly secretKeyLength: number;
	readonly cipherTextLength: number;
	readonly sharedSecretLength: 32;
	readonly seedLength: 64;
	keygen(seed?: Uint8Array): MlKemKeyPair;
	encapsulate(publicKey: Uint8Array, seed?: Uint8Array): MlKemEncapsulation;
	decapsulate(cipherText: Uint8Array, secretKey: Uint8Array): Uint8Array;
}

function createMlKemScheme(
	level: MlKemLevel,
	impl: typeof ml_kem768,
	publicKeyLength: number,
	secretKeyLength: number,
	cipherTextLength: number,
): MlKemScheme {
	return {
		level,
		publicKeyLength,
		secretKeyLength,
		cipherTextLength,
		sharedSecretLength: 32,
		seedLength: 64,
		keygen(seed?: Uint8Array): MlKemKeyPair {
			if (seed !== undefined && seed.length !== 64) {
				throw new RangeError(
					`ML-KEM-${level} seed must be 64 bytes, got ${seed.length}`,
				);
			}
			const kp = impl.keygen(seed);
			return { publicKey: kp.publicKey, secretKey: kp.secretKey };
		},
		encapsulate(publicKey: Uint8Array, seed?: Uint8Array): MlKemEncapsulation {
			if (publicKey.length !== publicKeyLength) {
				throw new RangeError(
					`ML-KEM-${level} publicKey must be ${publicKeyLength} bytes, got ${publicKey.length}`,
				);
			}
			if (seed !== undefined && seed.length !== 32) {
				throw new RangeError(
					`ML-KEM-${level} encaps seed must be 32 bytes, got ${seed.length}`,
				);
			}
			return impl.encapsulate(publicKey, seed);
		},
		decapsulate(cipherText: Uint8Array, secretKey: Uint8Array): Uint8Array {
			if (cipherText.length !== cipherTextLength) {
				throw new RangeError(
					`ML-KEM-${level} cipherText must be ${cipherTextLength} bytes, got ${cipherText.length}`,
				);
			}
			if (secretKey.length !== secretKeyLength) {
				throw new RangeError(
					`ML-KEM-${level} secretKey must be ${secretKeyLength} bytes, got ${secretKey.length}`,
				);
			}
			return impl.decapsulate(cipherText, secretKey);
		},
	};
}

export const MlKem512: MlKemScheme = createMlKemScheme(
	"512",
	ml_kem512,
	800,
	1632,
	768,
);
export const MlKem768: MlKemScheme = createMlKemScheme(
	"768",
	ml_kem768,
	1184,
	2400,
	1088,
);
export const MlKem1024: MlKemScheme = createMlKemScheme(
	"1024",
	ml_kem1024,
	1568,
	3168,
	1568,
);

export const MlKem = {
	MlKem512,
	MlKem768,
	MlKem1024,
	forLevel(level: MlKemLevel): MlKemScheme {
		switch (level) {
			case "512":
				return MlKem512;
			case "768":
				return MlKem768;
			case "1024":
				return MlKem1024;
		}
	},
} as const;
