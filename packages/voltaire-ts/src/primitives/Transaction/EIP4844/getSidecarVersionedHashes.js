import { hash as sha256 } from "../../../crypto/SHA256/hash.js";
import { ToVersionedHash } from "../../Blob/toVersionedHash.js";

const toVersionedHash = ToVersionedHash({ sha256 });

/**
 * Get the `blobVersionedHashes` a transaction must carry for a sidecar.
 *
 * @see https://voltaire.tevm.sh/primitives/transaction for Transaction documentation
 * @param {Pick<import('./BlobSidecarType.js').BlobSidecarType, 'commitments'>} sidecar
 * @returns {import('../types.js').VersionedHash[]} One versioned hash per commitment
 * @throws {import('../../Blob/errors.js').InvalidCommitmentSizeError} If a commitment is not 48 bytes
 * @example
 * ```javascript
 * import { getSidecarVersionedHashes } from './primitives/Transaction/EIP4844/getSidecarVersionedHashes.js';
 * const blobVersionedHashes = getSidecarVersionedHashes(sidecar);
 * ```
 */
export function getSidecarVersionedHashes(sidecar) {
	return sidecar.commitments.map(
		(commitment) =>
			/** @type {import('../types.js').VersionedHash} */ (
				/** @type {unknown} */ (
					toVersionedHash(
						/** @type {import('../../Blob/BlobType.js').Commitment} */ (
							commitment
						),
					)
				)
			),
	);
}
