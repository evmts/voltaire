import {
	assertBlob,
	backendError,
	expectAllCellsAndProofs,
} from "../../../crypto/KZG/peerDasValidation.js";
import { assertBlobCount } from "./assertBlobCount.js";
import {
	assertBlobSidecar,
	OSAKA_WRAPPER_VERSION,
} from "./assertBlobSidecar.js";
import { getSidecarVersionedHashes } from "./getSidecarVersionedHashes.js";

/**
 * Factory: Build an Osaka (EIP-7594) sidecar with cell proofs from blobs
 *
 * @see https://eips.ethereum.org/EIPS/eip-7594
 * @param {Object} deps - KZG backend, for example the `c-kzg` package with its trusted setup loaded
 * @param {(blob: Uint8Array) => Uint8Array} deps.blobToKzgCommitment
 * @param {import('../../../crypto/KZG/CellType.js').PeerDasBackend['computeCellsAndKzgProofs']} deps.computeCellsAndKzgProofs
 * @returns {(blobs: readonly Uint8Array[]) => import('./BlobSidecarType.js').BlobSidecarType} Function that builds a sidecar
 * @example
 * ```javascript
 * import { CreateBlobSidecar } from './primitives/Transaction/EIP4844/createBlobSidecar.js';
 * import * as ckzg from 'c-kzg';
 *
 * const createBlobSidecar = CreateBlobSidecar(ckzg);
 * const sidecar = createBlobSidecar(blobs);
 * ```
 */
export function CreateBlobSidecar({
	blobToKzgCommitment,
	computeCellsAndKzgProofs,
}) {
	/**
	 * @param {readonly Uint8Array[]} blobs - 1 to 6 blobs
	 * @returns {import('./BlobSidecarType.js').BlobSidecarType}
	 * @throws {import('../../Blob/errors.js').InvalidBlobCountError} If there are 0 or more than 6 blobs
	 * @throws {import('../../../crypto/KZG/errors.js').KzgError} If a blob is malformed or the backend fails
	 */
	return function createBlobSidecar(blobs) {
		assertBlobCount(blobs.length);
		for (const blob of blobs) {
			assertBlob(blob);
		}
		/** @type {Uint8Array[]} */
		const commitments = [];
		/** @type {Uint8Array[]} */
		const cellProofs = [];
		try {
			for (const blob of blobs) {
				commitments.push(blobToKzgCommitment(blob));
				const { proofs } = expectAllCellsAndProofs(
					computeCellsAndKzgProofs(blob),
				);
				cellProofs.push(...proofs);
			}
		} catch (error) {
			throw backendError("create blob sidecar", error);
		}
		/** @type {import('./BlobSidecarType.js').BlobSidecarType} */
		const sidecar = {
			wrapperVersion: OSAKA_WRAPPER_VERSION,
			blobs: [...blobs],
			commitments,
			cellProofs,
		};
		assertBlobSidecar(sidecar, getSidecarVersionedHashes(sidecar));
		return sidecar;
	};
}
