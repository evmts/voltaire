import { KZG } from "./KZG.js";

function canLoadTrustedSetup(): boolean {
	try {
		KZG.loadTrustedSetup();
		return true;
	} catch {
		return false;
	}
}

export const hasNativeKzg = canLoadTrustedSetup();

export function blobBatch(count: number) {
	const blobs: Uint8Array[] = [];
	const commitments: Uint8Array[] = [];
	const proofs: Uint8Array[] = [];
	for (let seed = 0; seed < count; seed++) {
		const blob = KZG.generateRandomBlob(seed);
		const commitment = KZG.Commitment(blob);
		blobs.push(blob);
		commitments.push(commitment);
		proofs.push(KZG.computeBlobKzgProof(blob, commitment));
	}
	return { blobs, commitments, proofs };
}
