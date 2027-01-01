import { Transaction as EthersTransaction, hexlify } from "ethers";
import { describe, expect, it, vi } from "vitest";
import {
	KzgError,
	KzgInvalidBlobError,
	KzgVerificationError,
} from "../../../crypto/KZG/errors.js";
import { Address } from "../../Address/index.js";
import {
	BlobArrayLengthMismatchError,
	InvalidBlobCountError,
} from "../../Blob/errors.js";
import {
	DecodingError,
	InvalidFormatError,
	InvalidLengthError,
	InvalidRangeError,
} from "../../errors/index.js";
import { decode } from "../../Rlp/decode.js";
import { encode } from "../../Rlp/encode.js";
import { EIP4844 } from "../Transaction.js";
import type { BlobSidecarType } from "./BlobSidecarType.js";
import type { TransactionEIP4844Type } from "./TransactionEIP4844Type.js";

const {
	CreateBlobSidecar,
	deserializeNetworkWrapper,
	getSidecarVersionedHashes,
	serialize,
	serializeNetworkWrapper,
	TransactionEIP4844,
	ValidateNetworkWrapper,
} = EIP4844;

const CELLS = 128;

/** Blob whose field elements all stay below the BLS modulus */
const blob = (fill: number) => {
	const out = new Uint8Array(131072).fill(fill);
	for (let i = 0; i < out.length; i += 32) out[i] = 0;
	return out;
};

// Deterministic stand-in for c-kzg. It binds commitment, cell index, and proof
// so a sidecar with any of them reordered fails verification.
const tag = (parts: number[]) => {
	const out = new Uint8Array(48);
	out.set(parts);
	return out;
};
const backend = {
	blobToKzgCommitment: (b: Uint8Array) => tag([0xc1, b[1] as number]),
	computeCells: (b: Uint8Array) =>
		Array.from({ length: CELLS }, () => b.slice(0, 2048)),
	computeCellsAndKzgProofs: (b: Uint8Array): [Uint8Array[], Uint8Array[]] => [
		backend.computeCells(b),
		Array.from({ length: CELLS }, (_, j) => tag([0xa1, b[1] as number, j])),
	],
	verifyCellKzgProofBatch: (
		commitments: Uint8Array[],
		indices: number[],
		cells: Uint8Array[],
		proofs: Uint8Array[],
	) =>
		cells.every(
			(cell, i) =>
				commitments[i]?.[1] === cell[1] &&
				proofs[i]?.[1] === cell[1] &&
				proofs[i]?.[2] === indices[i],
		),
};

const createBlobSidecar = CreateBlobSidecar(backend);
const validateNetworkWrapper = ValidateNetworkWrapper(backend);

const transaction = (
	sidecar: BlobSidecarType,
	overrides: Partial<TransactionEIP4844Type> = {},
): TransactionEIP4844Type => ({
	...TransactionEIP4844({
		chainId: 1n,
		nonce: 7n,
		maxPriorityFeePerGas: 1_000_000_000n,
		maxFeePerGas: 20_000_000_000n,
		gasLimit: 21_000n,
		to: Address("0x742d35cc6634c0532925a3b844bc9e7595f0beb0"),
		value: 0n,
		data: new Uint8Array(),
		accessList: [],
		maxFeePerBlobGas: 2_000_000_000n,
		blobVersionedHashes: getSidecarVersionedHashes(sidecar),
		yParity: 1,
		r: new Uint8Array(32).fill(1),
		s: new Uint8Array(32).fill(2),
	}),
	...overrides,
});

const fixture = (count = 2) => {
	const sidecar = createBlobSidecar(
		Array.from({ length: count }, (_, i) => blob(i + 1)),
	);
	return { sidecar, tx: transaction(sidecar) };
};

/** Encode arbitrary wrapper fields after the transaction body */
const wrap = (tx: TransactionEIP4844Type, rest: unknown[]) => {
	const body = decode(serialize(tx).subarray(1)).data;
	const rlp = encode([body, ...rest] as Parameters<typeof encode>[0]);
	const out = new Uint8Array(1 + rlp.length);
	out[0] = 3;
	out.set(rlp, 1);
	return out;
};

describe("CreateBlobSidecar", () => {
	it("flattens 128 cell proofs per blob in blob then cell order", () => {
		const { sidecar } = fixture(2);
		expect(sidecar.wrapperVersion).toBe(1);
		expect(sidecar.commitments).toHaveLength(2);
		expect(sidecar.cellProofs).toHaveLength(256);
		expect(sidecar.cellProofs[5]?.slice(0, 3)).toEqual(
			new Uint8Array([0xa1, 1, 5]),
		);
		expect(sidecar.cellProofs[128 + 5]?.slice(0, 3)).toEqual(
			new Uint8Array([0xa1, 2, 5]),
		);
	});

	it.each([0, 7])("rejects %i blobs before calling the backend", (count) => {
		const blobToKzgCommitment = vi.fn(backend.blobToKzgCommitment);
		const create = CreateBlobSidecar({ ...backend, blobToKzgCommitment });
		expect(() => create(Array.from({ length: count }, () => blob(1)))).toThrow(
			InvalidBlobCountError,
		);
		expect(blobToKzgCommitment).not.toHaveBeenCalled();
	});

	it("rejects short blobs and non-canonical field elements", () => {
		expect(() => createBlobSidecar([new Uint8Array(100)])).toThrow(
			KzgInvalidBlobError,
		);
		expect(() =>
			createBlobSidecar([new Uint8Array(131072).fill(0xff)]),
		).toThrow(KzgInvalidBlobError);
	});

	it("rejects a backend that returns one blob proof instead of cell proofs", () => {
		const create = CreateBlobSidecar({
			...backend,
			computeCellsAndKzgProofs: (b) => [backend.computeCells(b), [tag([1])]],
		});
		expect(() => create([blob(1)])).toThrow(KzgError);
	});
});

describe("getSidecarVersionedHashes", () => {
	it("matches the known hash of the point at infinity commitment", () => {
		const commitment = new Uint8Array(48);
		commitment[0] = 0xc0;
		const [hash] = getSidecarVersionedHashes({ commitments: [commitment] });
		expect(hexlify(hash as Uint8Array)).toBe(
			"0x010657f37554c781402a22917dee2f75def7ab966d7b770905398eba3c444014",
		);
	});
});

describe("serializeNetworkWrapper", () => {
	it.each([1, 6])("matches ethers for %i blobs", (count) => {
		const { tx, sidecar } = fixture(count);
		const raw = serializeNetworkWrapper(tx, sidecar);

		const parsed = EthersTransaction.from(hexlify(raw));
		expect(parsed.blobWrapperVersion).toBe(1);
		expect(parsed.blobs).toHaveLength(count);
		expect(parsed.blobVersionedHashes).toEqual(
			tx.blobVersionedHashes.map((h) => hexlify(h)),
		);
		expect(parsed.serialized === hexlify(raw)).toBe(true);
		expect(parsed.hash).toBe(hexlify(EIP4844.hash(tx)));
	});

	it("refuses a sidecar for another transaction", () => {
		const { tx } = fixture(1);
		const other = createBlobSidecar([blob(9)]);
		expect(() => serializeNetworkWrapper(tx, other)).toThrow(
			InvalidFormatError,
		);
	});

	it.each<[string, Partial<BlobSidecarType>, new (...a: never[]) => Error]>([
		["wrapper version", { wrapperVersion: 0 as 1 }, InvalidFormatError],
		["no blobs", { blobs: [] }, InvalidBlobCountError],
		["commitment count", { commitments: [] }, BlobArrayLengthMismatchError],
		[
			"one proof per blob",
			{ cellProofs: [tag([1])] },
			BlobArrayLengthMismatchError,
		],
		["blob size", { blobs: [new Uint8Array(1)] }, InvalidLengthError],
		[
			"commitment size",
			{ commitments: [new Uint8Array(47)] },
			InvalidLengthError,
		],
		[
			"proof size",
			{ cellProofs: Array.from({ length: CELLS }, () => new Uint8Array(47)) },
			InvalidLengthError,
		],
	])("rejects a bad %s", (_name, override, error) => {
		const { tx, sidecar } = fixture(1);
		expect(() =>
			serializeNetworkWrapper(tx, { ...sidecar, ...override }),
		).toThrow(error);
	});

	it("rejects a versioned hash count that differs from the blob count", () => {
		const { tx, sidecar } = fixture(2);
		expect(() =>
			serializeNetworkWrapper(
				{ ...tx, blobVersionedHashes: tx.blobVersionedHashes.slice(1) },
				sidecar,
			),
		).toThrow(BlobArrayLengthMismatchError);
	});
});

describe("deserializeNetworkWrapper", () => {
	it("round trips", () => {
		const { tx, sidecar } = fixture(2);
		const decoded = deserializeNetworkWrapper(
			serializeNetworkWrapper(tx, sidecar),
		);
		expect(serialize(decoded.transaction)).toEqual(serialize(tx));
		expect(decoded.sidecar.wrapperVersion).toBe(1);
		expect(decoded.sidecar.commitments).toEqual(sidecar.commitments);
		expect(decoded.sidecar.cellProofs).toEqual(sidecar.cellProofs);
		expect(
			decoded.sidecar.blobs.every(
				(b, i) => hexlify(b) === hexlify(sidecar.blobs[i] as Uint8Array),
			),
		).toBe(true);
	});

	it("names the pre-Osaka wrapper", () => {
		const { tx, sidecar } = fixture(1);
		const legacy = wrap(tx, [
			sidecar.blobs,
			sidecar.commitments,
			[sidecar.cellProofs[0]],
		]);
		expect(() => deserializeNetworkWrapper(legacy)).toThrow(/pre-Osaka/);
	});

	it("rejects a transaction without a sidecar", () => {
		const { tx } = fixture(1);
		expect(() => deserializeNetworkWrapper(serialize(tx))).toThrow(
			/no sidecar/,
		);
	});

	it.each([[[]], [[0]], [[2]], [[1, 1]]])(
		"rejects wrapper version bytes %j",
		(version) => {
			const { tx, sidecar } = fixture(1);
			const raw = wrap(tx, [
				new Uint8Array(version),
				sidecar.blobs,
				sidecar.commitments,
				sidecar.cellProofs,
			]);
			expect(() => deserializeNetworkWrapper(raw)).toThrow(
				/unsupported wrapper version/,
			);
		},
	);

	it("rejects empty input, other types, non-lists, and trailing bytes", () => {
		const { tx, sidecar } = fixture(1);
		const raw = serializeNetworkWrapper(tx, sidecar);
		expect(() => deserializeNetworkWrapper(new Uint8Array())).toThrow(
			DecodingError,
		);
		expect(() => deserializeNetworkWrapper(raw.subarray(1))).toThrow(
			DecodingError,
		);
		expect(() => deserializeNetworkWrapper(new Uint8Array([3, 0x80]))).toThrow(
			/expected list/,
		);
		const trailing = new Uint8Array(raw.length + 1);
		trailing.set(raw);
		expect(() => deserializeNetworkWrapper(trailing)).toThrow(/Extra data/);
	});

	it("rejects a sidecar whose commitment does not match the transaction", () => {
		const { tx, sidecar } = fixture(1);
		const raw = wrap(tx, [
			new Uint8Array([1]),
			sidecar.blobs,
			[tag([0xc1, 99])],
			sidecar.cellProofs,
		]);
		expect(() => deserializeNetworkWrapper(raw)).toThrow(/does not match/);
	});
});

describe("ValidateNetworkWrapper", () => {
	it("accepts a valid pair and verifies every cell in one batch", () => {
		const verify = vi.fn(backend.verifyCellKzgProofBatch);
		const { tx, sidecar } = fixture(2);
		ValidateNetworkWrapper({ ...backend, verifyCellKzgProofBatch: verify })(
			tx,
			sidecar,
		);
		expect(verify).toHaveBeenCalledOnce();
		const [commitments, indices, cells, proofs] = verify.mock
			.calls[0] as Parameters<typeof backend.verifyCellKzgProofBatch>;
		expect(commitments[127]).toBe(sidecar.commitments[0]);
		expect(commitments[128]).toBe(sidecar.commitments[1]);
		expect([indices[127], indices[128], indices[255]]).toEqual([127, 0, 127]);
		expect(cells).toHaveLength(256);
		expect(proofs).toEqual(sidecar.cellProofs);
	});

	it("rejects reordered cell proofs", () => {
		const { tx, sidecar } = fixture(1);
		const cellProofs = [...sidecar.cellProofs].reverse();
		expect(() =>
			validateNetworkWrapper(tx, { ...sidecar, cellProofs }),
		).toThrow(KzgVerificationError);
	});

	it("rejects a swapped blob", () => {
		const { tx, sidecar } = fixture(1);
		expect(() =>
			validateNetworkWrapper(tx, { ...sidecar, blobs: [blob(8)] }),
		).toThrow(KzgVerificationError);
	});

	it("enforces the EIP-7825 gas cap at the boundary", () => {
		const { sidecar } = fixture(1);
		const at = transaction(sidecar, { gasLimit: 16_777_216n });
		const above = transaction(sidecar, { gasLimit: 16_777_217n });
		expect(() => validateNetworkWrapper(at, sidecar)).not.toThrow();
		expect(() => validateNetworkWrapper(above, sidecar)).toThrow(
			InvalidRangeError,
		);
	});

	it("wraps backend failures in KzgError", () => {
		const { tx, sidecar } = fixture(1);
		const validate = ValidateNetworkWrapper({
			...backend,
			verifyCellKzgProofBatch: () => {
				throw new Error("bad point");
			},
		});
		expect(() => validate(tx, sidecar)).toThrow(KzgError);
		expect(() => validate(tx, sidecar)).toThrow(/bad point/);
	});
});
