import { keccak_256 } from "@noble/hashes/sha3.js";
import * as Rlp from "../Rlp/index.js";

/**
 * EIP-8141 Frame Transactions (Type 0x06), EIP-8250 Keyed Nonces, and EIP-8288 Aggregation Claims.
 */

export const FRAME_TX_TYPE = 0x06 as const;
export const MAX_FRAMES = 64 as const;
export const EIP8288_CLAIM_BYTES = 65 as const;

export type FrameModeName = "default" | "verify" | "sender";
export const FRAME_MODE = {
	default: 0,
	verify: 1,
	sender: 2,
} as const;

export interface FrameCall {
	readonly mode: FrameModeName;
	readonly target: `0x${string}`;
	readonly gasLimit: bigint;
	readonly data: Uint8Array;
}

export interface Eip8288ClaimData {
	readonly scheme: number;
	readonly dataHash: Uint8Array;
	readonly vkHash: Uint8Array;
}

export interface FrameTransactionData {
	readonly type: typeof FRAME_TX_TYPE;
	readonly chainId: bigint;
	readonly nonceKey: bigint;
	readonly nonce: bigint;
	readonly sender: `0x${string}`;
	readonly maxPriorityFeePerGas: bigint;
	readonly maxFeePerGas: bigint;
	readonly frames: readonly FrameCall[];
	readonly claims: readonly Eip8288ClaimData[];
}

export interface FrameTransactionInput {
	readonly chainId: bigint;
	readonly nonceKey?: bigint;
	readonly nonce: bigint;
	readonly sender: `0x${string}`;
	readonly maxPriorityFeePerGas: bigint;
	readonly maxFeePerGas: bigint;
	readonly frames: readonly FrameCall[];
	readonly claims?: readonly Eip8288ClaimData[];
}

function hexToBytes(hex: string): Uint8Array {
	const clean = hex.startsWith("0x") ? hex.slice(2) : hex;
	if (clean.length % 2 !== 0) {
		throw new RangeError(`Invalid hex length: ${hex}`);
	}
	const out = new Uint8Array(clean.length / 2);
	for (let i = 0; i < out.length; i++) {
		out[i] = Number.parseInt(clean.slice(i * 2, i * 2 + 2), 16);
	}
	return out;
}

function bytesToHex(bytes: Uint8Array): `0x${string}` {
	let hex = "0x";
	for (const byte of bytes) {
		hex += byte.toString(16).padStart(2, "0");
	}
	return hex as `0x${string}`;
}

function bigintToMinimalBytes(value: bigint): Uint8Array {
	if (value < 0n) {
		throw new RangeError(`Unsigned integer required, got ${value}`);
	}
	if (value === 0n) return new Uint8Array(0);
	let hex = value.toString(16);
	if (hex.length % 2 !== 0) hex = `0${hex}`;
	return hexToBytes(hex);
}

function minimalBytesToBigint(bytes: Uint8Array): bigint {
	if (bytes.length === 0) return 0n;
	if (bytes[0] === 0) {
		throw new RangeError("Non-canonical RLP integer: leading zero byte");
	}
	let value = 0n;
	for (const byte of bytes) {
		value = (value << 8n) | BigInt(byte);
	}
	return value;
}

const MAX_U64 = (1n << 64n) - 1n;
const MAX_U256 = (1n << 256n) - 1n;

function assertUnsignedRange(name: string, value: bigint, max: bigint): void {
	if (value < 0n || value > max) {
		throw new RangeError(`${name} out of range: ${value}`);
	}
}

function validateAddress(addr: string): Uint8Array {
	if (!/^0x[0-9a-fA-F]{40}$/.test(addr)) {
		throw new RangeError(`Invalid 20-byte Ethereum address: ${addr}`);
	}
	return hexToBytes(addr);
}

/** Encode EIP-8250 192-bit nonceKey + 64-bit sequence into a single 256-bit keyed nonce. */
export function encodeKeyedNonce(nonceKey: bigint, sequence: bigint): bigint {
	if (nonceKey < 0n || nonceKey >= 1n << 192n) {
		throw new RangeError("EIP-8250 nonceKey must fit in 192 bits");
	}
	if (sequence < 0n || sequence >= 1n << 64n) {
		throw new RangeError("EIP-8250 nonce sequence must fit in 64 bits");
	}
	return (nonceKey << 64n) | sequence;
}

/** Decode an EIP-8250 256-bit keyed nonce into `{ nonceKey, sequence }`. */
export function decodeKeyedNonce(keyedNonce: bigint): {
	readonly nonceKey: bigint;
	readonly sequence: bigint;
} {
	if (keyedNonce < 0n || keyedNonce >= 1n << 256n) {
		throw new RangeError("Keyed nonce must fit in 256 bits");
	}
	return {
		nonceKey: keyedNonce >> 64n,
		sequence: keyedNonce & ((1n << 64n) - 1n),
	};
}

/** Encode a single EIP-8288 dependency claim into its canonical 65-byte representation. */
export function encodeClaim(claim: Eip8288ClaimData): Uint8Array {
	if (
		!Number.isInteger(claim.scheme) ||
		claim.scheme < 0 ||
		claim.scheme > 255
	) {
		throw new RangeError(`Invalid EIP-8288 scheme id: ${claim.scheme}`);
	}
	if (claim.dataHash.length !== 32) {
		throw new RangeError(`EIP-8288 dataHash must be 32 bytes`);
	}
	if (claim.vkHash.length !== 32) {
		throw new RangeError(`EIP-8288 vkHash must be 32 bytes`);
	}
	const out = new Uint8Array(EIP8288_CLAIM_BYTES);
	out[0] = claim.scheme;
	out.set(claim.dataHash, 1);
	out.set(claim.vkHash, 33);
	return out;
}

/** Decode a canonical 65-byte EIP-8288 dependency claim. */
export function decodeClaim(bytes: Uint8Array): Eip8288ClaimData {
	if (bytes.length !== EIP8288_CLAIM_BYTES) {
		throw new RangeError(
			`EIP-8288 claim must be ${EIP8288_CLAIM_BYTES} bytes, got ${bytes.length}`,
		);
	}
	return {
		scheme: bytes[0] ?? 0,
		dataHash: bytes.slice(1, 33),
		vkHash: bytes.slice(33, 65),
	};
}

export const Eip8288Claim = {
	BYTES: EIP8288_CLAIM_BYTES,
	encode: encodeClaim,
	decode: decodeClaim,
} as const;

function modeToCode(mode: FrameModeName): number {
	if (mode === "default") return FRAME_MODE.default;
	if (mode === "verify") return FRAME_MODE.verify;
	if (mode === "sender") return FRAME_MODE.sender;
	throw new RangeError(`Invalid EIP-8141 frame mode: ${String(mode)}`);
}

function codeToMode(code: number): FrameModeName {
	if (code === 0) return "default";
	if (code === 1) return "verify";
	if (code === 2) return "sender";
	throw new RangeError(`Invalid EIP-8141 frame mode: ${code}`);
}

function create(input: FrameTransactionInput): FrameTransactionData {
	assertUnsignedRange("chainId", input.chainId, MAX_U64);
	assertUnsignedRange(
		"maxPriorityFeePerGas",
		input.maxPriorityFeePerGas,
		MAX_U256,
	);
	assertUnsignedRange("maxFeePerGas", input.maxFeePerGas, MAX_U256);
	validateAddress(input.sender);
	if (input.frames.length === 0 || input.frames.length > MAX_FRAMES) {
		throw new RangeError(
			`EIP-8141 frame count must be between 1 and ${MAX_FRAMES}, got ${input.frames.length}`,
		);
	}
	const clonedFrames: FrameCall[] = input.frames.map((frame) => {
		modeToCode(frame.mode);
		validateAddress(frame.target);
		assertUnsignedRange("gasLimit", frame.gasLimit, MAX_U64);
		return {
			mode: frame.mode,
			target: frame.target.toLowerCase() as `0x${string}`,
			gasLimit: frame.gasLimit,
			data: new Uint8Array(frame.data),
		};
	});
	const nonceKey = input.nonceKey ?? 0n;
	encodeKeyedNonce(nonceKey, input.nonce); // validates bit widths
	const claims = (input.claims ?? []).map((claim) => {
		encodeClaim(claim);
		return {
			scheme: claim.scheme,
			dataHash: new Uint8Array(claim.dataHash),
			vkHash: new Uint8Array(claim.vkHash),
		};
	});
	return {
		type: FRAME_TX_TYPE,
		chainId: input.chainId,
		nonceKey,
		nonce: input.nonce,
		sender: input.sender.toLowerCase() as `0x${string}`,
		maxPriorityFeePerGas: input.maxPriorityFeePerGas,
		maxFeePerGas: input.maxFeePerGas,
		frames: clonedFrames,
		claims,
	};
}

function encodePayload(
	tx: FrameTransactionData,
	maskVerifyData: boolean,
): Uint8Array {
	const keyedNonce = encodeKeyedNonce(tx.nonceKey, tx.nonce);
	const encodedFrames = tx.frames.map((f) => [
		bigintToMinimalBytes(BigInt(modeToCode(f.mode))),
		validateAddress(f.target),
		bigintToMinimalBytes(f.gasLimit),
		maskVerifyData && f.mode === "verify" ? new Uint8Array(0) : f.data,
	]);
	const encodedClaims = tx.claims.map((c) => encodeClaim(c));
	const rlpBody = Rlp.encode([
		bigintToMinimalBytes(tx.chainId),
		bigintToMinimalBytes(keyedNonce),
		validateAddress(tx.sender),
		bigintToMinimalBytes(tx.maxPriorityFeePerGas),
		bigintToMinimalBytes(tx.maxFeePerGas),
		encodedFrames,
		encodedClaims,
	]);
	const out = new Uint8Array(1 + rlpBody.length);
	out[0] = FRAME_TX_TYPE;
	out.set(rlpBody, 1);
	return out;
}

function serialize(tx: FrameTransactionData): Uint8Array {
	return encodePayload(tx, false);
}

/**
 * Compute the canonical EIP-8141 signature hash (`Keccak256(0x06 || RLP(...))`)
 * with every `VERIFY` frame's calldata masked to empty bytes.
 */
function getSigningHash(tx: FrameTransactionData): Uint8Array {
	return keccak_256(encodePayload(tx, true));
}

function deserialize(bytes: Uint8Array): FrameTransactionData {
	if (bytes.length < 2 || bytes[0] !== FRAME_TX_TYPE) {
		throw new RangeError("Expected EIP-8141 Type 0x06 FrameTransaction prefix");
	}
	const decoded = Rlp.decode(bytes.subarray(1));
	if (decoded.data.type !== "list" || decoded.data.value.length !== 7) {
		throw new RangeError("Invalid EIP-8141 RLP list structure");
	}
	const items = decoded.data.value;
	const readBytes = (idx: number): Uint8Array => {
		const item = items[idx];
		if (item?.type !== "bytes") {
			throw new RangeError(`Expected bytes at EIP-8141 field ${idx}`);
		}
		return item.value;
	};
	const chainId = minimalBytesToBigint(readBytes(0));
	const { nonceKey, sequence } = decodeKeyedNonce(
		minimalBytesToBigint(readBytes(1)),
	);
	const senderBytes = readBytes(2);
	if (senderBytes.length !== 20) {
		throw new RangeError("Invalid sender length in EIP-8141 transaction");
	}
	const sender = bytesToHex(senderBytes);
	const maxPriorityFeePerGas = minimalBytesToBigint(readBytes(3));
	const maxFeePerGas = minimalBytesToBigint(readBytes(4));

	const framesNode = items[5];
	if (framesNode?.type !== "list") {
		throw new RangeError("Expected frames list in EIP-8141 transaction");
	}
	const frames: FrameCall[] = framesNode.value.map((entry) => {
		if (entry.type !== "list" || entry.value.length !== 4) {
			throw new RangeError("Invalid EIP-8141 frame tuple");
		}
		const [m, t, g, d] = entry.value;
		if (
			m?.type !== "bytes" ||
			t?.type !== "bytes" ||
			g?.type !== "bytes" ||
			d?.type !== "bytes"
		) {
			throw new RangeError("Invalid EIP-8141 frame tuple field types");
		}
		if (t.value.length !== 20) {
			throw new RangeError(
				"Invalid frame target length in EIP-8141 transaction",
			);
		}
		return {
			mode: codeToMode(Number(minimalBytesToBigint(m.value))),
			target: bytesToHex(t.value),
			gasLimit: minimalBytesToBigint(g.value),
			data: d.value,
		};
	});

	const claimsNode = items[6];
	if (claimsNode?.type !== "list") {
		throw new RangeError("Expected claims list in EIP-8141 transaction");
	}
	const claims: Eip8288ClaimData[] = claimsNode.value.map((entry) => {
		if (entry.type !== "bytes") {
			throw new RangeError("Expected bytes for EIP-8288 claim");
		}
		return decodeClaim(entry.value);
	});

	return create({
		chainId,
		nonceKey,
		nonce: sequence,
		sender,
		maxPriorityFeePerGas,
		maxFeePerGas,
		frames,
		claims,
	});
}

export const FrameTransaction = {
	TYPE: FRAME_TX_TYPE,
	MAX_FRAMES,
	MODE: FRAME_MODE,
	create,
	serialize,
	deserialize,
	getSigningHash,
	encodeKeyedNonce,
	decodeKeyedNonce,
} as const;
