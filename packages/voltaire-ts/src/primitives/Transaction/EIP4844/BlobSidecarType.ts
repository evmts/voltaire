import type { TransactionEIP4844Type } from "./TransactionEIP4844Type.js";

/**
 * Osaka blob sidecar (EIP-7594, wrapper version 1)
 *
 * `cellProofs` is flat: proofs `[i * 128, (i + 1) * 128)` belong to `blobs[i]`,
 * in cell order.
 *
 * @see https://eips.ethereum.org/EIPS/eip-7594
 */
export type BlobSidecarType = {
	/** Always 1. The pre-Osaka EIP-4844 wrapper carries no version. */
	readonly wrapperVersion: 1;
	/** 1 to 6 blobs of 131072 bytes */
	readonly blobs: readonly Uint8Array[];
	/** One 48-byte KZG commitment per blob */
	readonly commitments: readonly Uint8Array[];
	/** 128 KZG cell proofs of 48 bytes per blob */
	readonly cellProofs: readonly Uint8Array[];
};

/**
 * Blob transaction together with the sidecar it is gossiped with
 */
export type NetworkWrapperType = {
	transaction: TransactionEIP4844Type;
	sidecar: BlobSidecarType;
};
