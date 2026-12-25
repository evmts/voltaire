import { KzgVerificationError } from "../../../crypto/KZG/errors.js";
import {
	assertBlob,
	backendError,
	expectAllCells,
} from "../../../crypto/KZG/peerDasValidation.js";
import { OSAKA } from "../../Hardfork/constants.js";
import { validateGasLimit } from "../validateGasLimit.js";
import { assertBlobSidecar } from "./assertBlobSidecar.js";

/**
 * Factory: Validate a blob transaction and sidecar against the Osaka rules
 *
 * Checks the EIP-7825 gas limit cap and every EIP-7594 wrapper rule: counts,
 * sizes, versioned hashes, and all cell proofs in one batch. Does not check
 * the signature, fees, nonce, or balance.
 *
 * @see https://eips.ethereum.org/EIPS/eip-7594
 * @param {Object} deps - KZG backend, for example the `c-kzg` package with its trusted setup loaded
 * @param {import('../../../crypto/KZG/CellType.js').PeerDasBackend['computeCells']} deps.computeCells
 * @param {import('../../../crypto/KZG/CellType.js').PeerDasBackend['verifyCellKzgProofBatch']} deps.verifyCellKzgProofBatch
 * @returns {(tx: import('./TransactionEIP4844Type.js').TransactionEIP4844Type, sidecar: import('./BlobSidecarType.js').BlobSidecarType) => void} Function that throws if the pair is invalid
 * @example
 * ```javascript
 * import { ValidateNetworkWrapper } from './primitives/Transaction/EIP4844/validateNetworkWrapper.js';
 * import * as ckzg from 'c-kzg';
 *
 * const validateNetworkWrapper = ValidateNetworkWrapper(ckzg);
 * validateNetworkWrapper(tx, sidecar);
 * ```
 */
export function ValidateNetworkWrapper({
	computeCells,
	verifyCellKzgProofBatch,
}) {
	/**
	 * @param {import('./TransactionEIP4844Type.js').TransactionEIP4844Type} tx
	 * @param {import('./BlobSidecarType.js').BlobSidecarType} sidecar
	 * @returns {void}
	 * @throws {import('../../errors/index.js').ValidationError} If the gas limit or sidecar structure is invalid
	 * @throws {KzgVerificationError} If the cell proofs do not verify
	 * @throws {import('../../../crypto/KZG/errors.js').KzgError} If a blob is malformed or the backend fails
	 */
	return function validateNetworkWrapper(tx, sidecar) {
		validateGasLimit.call(tx, { hardfork: OSAKA });
		assertBlobSidecar(sidecar, tx.blobVersionedHashes);
		for (const blob of sidecar.blobs) {
			assertBlob(blob);
		}
		let valid = false;
		try {
			const cells = sidecar.blobs.map((blob) =>
				expectAllCells(computeCells(blob)),
			);
			valid = verifyCellKzgProofBatch(
				cells.flatMap((row, i) =>
					row.map(() => /** @type {Uint8Array} */ (sidecar.commitments[i])),
				),
				cells.flatMap((row) => row.map((_, cellIndex) => cellIndex)),
				cells.flat(),
				[...sidecar.cellProofs],
			);
		} catch (error) {
			throw backendError("validate blob sidecar", error);
		}
		if (valid !== true) {
			throw new KzgVerificationError(
				"Blob sidecar cell proofs do not match its blobs and commitments",
				{
					code: -32602,
					docsPath: "/primitives/transaction/eip4844#osaka-network-wrapper",
				},
			);
		}
	};
}
