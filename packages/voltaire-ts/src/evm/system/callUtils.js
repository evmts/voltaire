import { memoryExpansionCost as frameMemoryExpansionCost } from "../Frame/memoryExpansionCost.js";

/**
 * Shared utilities for CALL-type and CREATE-type opcodes.
 */

/**
 * Pop value from stack
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @returns {{value: bigint, error: null} | {value: null, error: import("../Frame/FrameType.js").EvmError}}
 */
export function popStack(frame) {
	if (frame.stack.length === 0) {
		return { value: null, error: { type: "StackUnderflow" } };
	}
	const value = /** @type {bigint} */ (frame.stack.pop());
	return { value, error: null };
}

/**
 * Push value to stack
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {bigint} value
 * @returns {import("../Frame/FrameType.js").EvmError | null}
 */
export function pushStack(frame, value) {
	if (frame.stack.length >= 1024) {
		return { type: "StackOverflow" };
	}
	frame.stack.push(value);
	return null;
}

/**
 * Consume gas from frame
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {bigint} amount
 * @returns {import("../Frame/FrameType.js").EvmError | null}
 */
export function consumeGas(frame, amount) {
	if (frame.gasRemaining < amount) {
		frame.gasRemaining = 0n;
		return { type: "OutOfGas" };
	}
	frame.gasRemaining -= amount;
	return null;
}

/**
 * Read byte from memory
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {number} offset
 * @returns {number}
 */
export function readMemory(frame, offset) {
	return frame.memory.get(offset) ?? 0;
}

/**
 * Write byte to memory
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {number} offset
 * @param {number} value
 */
export function writeMemory(frame, offset, value) {
	frame.memory.set(offset, value);
}

/**
 * Calculate word count (32-byte words)
 * @param {number} bytes
 * @returns {number}
 */
export function wordCount(bytes) {
	return Math.ceil(bytes / 32);
}

/**
 * Calculate word-aligned size
 * @param {number} bytes
 * @returns {number}
 */
export function wordAlignedSize(bytes) {
	return wordCount(bytes) * 32;
}

/**
 * Calculate exact BigInt memory expansion cost
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {number | bigint} endBytes
 * @returns {bigint}
 */
export function memoryExpansionCost(frame, endBytes) {
	return frameMemoryExpansionCost(frame, endBytes);
}

/**
 * Convert bigint address to 20-byte Uint8Array
 * @param {bigint} addr
 * @returns {import("../../primitives/Address/AddressType.js").AddressType}
 */
export function bigintToAddress(addr) {
	const bytes = new Uint8Array(20);
	let val = addr;
	for (let i = 19; i >= 0; i--) {
		bytes[i] = Number(val & 0xffn);
		val >>= 8n;
	}
	return /** @type {import("../../primitives/Address/AddressType.js").AddressType} */ (
		bytes
	);
}

/**
 * Convert 20-byte address to bigint
 * @param {Uint8Array} addr
 * @returns {bigint}
 */
export function addressToBigint(addr) {
	let result = 0n;
	for (let i = 0; i < 20; i++) {
		result = (result << 8n) | BigInt(addr[i] ?? 0);
	}
	return result;
}

/**
 * Validate memory region bounds for CALL-type opcodes (zero-length regions ignore offset).
 * @param {bigint} inOffset
 * @param {bigint} inLength
 * @param {bigint} outOffset
 * @param {bigint} outLength
 * @returns {{ inOff: number; inLen: number; outOff: number; outLen: number; maxEnd: number } | null}
 */
export function parseCallMemoryBounds(
	inOffset,
	inLength,
	outOffset,
	outLength,
) {
	const maxSafe = BigInt(Number.MAX_SAFE_INTEGER);
	if (inLength > maxSafe || outLength > maxSafe) return null;
	if (inLength > 0n && inOffset > maxSafe) return null;
	if (outLength > 0n && outOffset > maxSafe) return null;

	const inLen = Number(inLength);
	const outLen = Number(outLength);
	const inOff = inLen > 0 ? Number(inOffset) : 0;
	const outOff = outLen > 0 ? Number(outOffset) : 0;
	const inEnd = inLen > 0 ? inOff + inLen : 0;
	const outEnd = outLen > 0 ? outOff + outLen : 0;
	const maxEnd = Math.max(inEnd, outEnd);
	if (maxEnd > Number.MAX_SAFE_INTEGER) return null;
	return { inOff, inLen, outOff, outLen, maxEnd };
}

/**
 * Expand frame memory to cover `endBytes` if positive, and read a slice `[off..off+len)`.
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {number} endBytes
 * @param {number} off
 * @param {number} len
 * @returns {Uint8Array}
 */
function expandAndReadMemory(frame, endBytes, off, len) {
	if (endBytes > 0) {
		const newSize = wordAlignedSize(endBytes);
		if (newSize > frame.memorySize) frame.memorySize = newSize;
	}
	const out = new Uint8Array(len);
	for (let i = 0; i < len; i++) {
		out[i] = readMemory(frame, off + i);
	}
	return out;
}

/**
 * Compute EIP-150 base, forwarded, and stipend-adjusted gas for a CALL-family opcode.
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {bigint} requestedGas
 * @param {bigint} transferValue
 * @param {number} maxEnd
 */
function computeCallGas(frame, requestedGas, transferValue, maxEnd) {
	let gasCost = 700n;
	if (transferValue > 0n) gasCost += 9000n;
	if (maxEnd > 0) gasCost += memoryExpansionCost(frame, maxEnd);
	const gasLimit =
		requestedGas > BigInt(Number.MAX_SAFE_INTEGER)
			? BigInt(Number.MAX_SAFE_INTEGER)
			: requestedGas;
	const gasAfterCharge =
		frame.gasRemaining >= gasCost ? frame.gasRemaining - gasCost : 0n;
	const maxGas = gasAfterCharge - gasAfterCharge / 64n;
	const forwardedGas = gasLimit < maxGas ? gasLimit : maxGas;
	const availableGas = transferValue > 0n ? forwardedGas + 2300n : forwardedGas;
	return { gasCost, forwardedGas, availableGas };
}

/**
 * Shared post-pop execution for CALL / CALLCODE / DELEGATECALL / STATICCALL.
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {import("../Host/HostType.js").BrandedHost | undefined} host
 * @param {{
 *   callType: "CALL" | "CALLCODE" | "DELEGATECALL" | "STATICCALL";
 *   gas: bigint;
 *   address: bigint;
 *   value: bigint;
 *   transferValue: bigint;
 *   caller: import("../../primitives/Address/AddressType.js").AddressType;
 *   isStatic: boolean;
 *   collectLogs: boolean;
 *   inOffset: bigint;
 *   inLength: bigint;
 *   outOffset: bigint;
 *   outLength: bigint;
 * }} opts
 * @returns {import("../Frame/FrameType.js").EvmError | null}
 */
export function executeCall(frame, host, opts) {
	const bounds = parseCallMemoryBounds(
		opts.inOffset,
		opts.inLength,
		opts.outOffset,
		opts.outLength,
	);
	if (!bounds) return { type: "OutOfBounds" };

	const { gasCost, forwardedGas, availableGas } = computeCallGas(
		frame,
		opts.gas,
		opts.transferValue,
		bounds.maxEnd,
	);
	const gasErr = consumeGas(frame, gasCost + forwardedGas);
	if (gasErr) return gasErr;

	const inputData = expandAndReadMemory(
		frame,
		bounds.maxEnd,
		bounds.inOff,
		bounds.inLen,
	);

	if (frame.callDepth >= 1024) {
		frame.gasRemaining += forwardedGas;
		frame.returnData = new Uint8Array(0);
		const pushErr = pushStack(frame, 0n);
		if (pushErr) return pushErr;
		frame.pc += 1;
		return null;
	}

	if (!host?.call) {
		return {
			type: "NotImplemented",
			message: `${opts.callType} requires host.call() - use guillotine or guillotine-mini for full EVM execution`,
		};
	}

	const result = host.call({
		callType: opts.callType,
		target: bigintToAddress(opts.address),
		value: opts.value,
		gasLimit: availableGas,
		input: inputData,
		caller: opts.caller,
		isStatic: opts.isStatic,
		depth: frame.callDepth + 1,
	});

	return finishCallResult(
		frame,
		result,
		bounds,
		availableGas,
		opts.collectLogs,
	);
}

/**
 * Apply child call result to caller frame (discarding refunds/logs on revert/failure).
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {import("../InstructionHandlerType.js").CallResult} result
 * @param {{ outOff: number; outLen: number }} bounds
 * @param {bigint} availableGas
 * @param {boolean} collectLogs
 * @returns {import("../Frame/FrameType.js").EvmError | null}
 */
function finishCallResult(frame, result, bounds, availableGas, collectLogs) {
	frame.returnData = result.output;
	const copyLen = Math.min(bounds.outLen, result.output.length);
	for (let i = 0; i < copyLen; i++) {
		writeMemory(
			frame,
			bounds.outOff + i,
			/** @type {number} */ (result.output[i]),
		);
	}

	const unusedGas = availableGas - result.gasUsed;
	if (unusedGas > 0n) {
		frame.gasRemaining += unusedGas;
	}
	if (result.success) {
		if (result.gasRefund > 0n) {
			frame.gasRefunds = (frame.gasRefunds ?? 0n) + result.gasRefund;
		}
		if (collectLogs && result.logs && result.logs.length > 0) {
			frame.logs = frame.logs ?? [];
			frame.logs.push(...result.logs);
		}
	}

	const pushErr = pushStack(frame, result.success ? 1n : 0n);
	if (pushErr) return pushErr;
	frame.pc += 1;
	return null;
}

/**
 * Parse and validate CREATE/CREATE2 initcode bounds.
 * @param {bigint} offset
 * @param {bigint} length
 * @returns {{ off: number; len: number; endBytes: number } | null}
 */
function parseCreateBounds(offset, length) {
	const maxSafe = BigInt(Number.MAX_SAFE_INTEGER);
	if (length > maxSafe || (length > 0n && offset > maxSafe)) return null;
	const len = Number(length);
	const off = len > 0 ? Number(offset) : 0;
	return { off, len, endBytes: len > 0 ? off + len : 0 };
}

/**
 * Shared post-pop execution for CREATE / CREATE2.
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {import("../Host/HostType.js").BrandedHost | undefined} host
 * @param {{ opName: "CREATE" | "CREATE2"; value: bigint; offset: bigint; length: bigint; salt?: bigint }} opts
 * @returns {import("../Frame/FrameType.js").EvmError | null}
 */
export function executeCreate(frame, host, opts) {
	const bounds = parseCreateBounds(opts.offset, opts.length);
	if (!bounds) return { type: "OutOfBounds" };

	const perWordCost = opts.opName === "CREATE2" ? 8n : 2n;
	let gasCost = 32000n + BigInt(wordCount(bounds.len)) * perWordCost;
	if (bounds.len > 0) gasCost += memoryExpansionCost(frame, bounds.endBytes);

	const gasErr = consumeGas(frame, gasCost);
	if (gasErr) return gasErr;

	const initCode = expandAndReadMemory(
		frame,
		bounds.endBytes,
		bounds.off,
		bounds.len,
	);

	frame.returnData = new Uint8Array(0);
	if (frame.callDepth >= 1024) {
		const pushErr = pushStack(frame, 0n);
		if (pushErr) return pushErr;
		frame.pc += 1;
		return null;
	}

	if (!host?.create) {
		return {
			type: "NotImplemented",
			message: `${opts.opName} requires host.create() - use guillotine or guillotine-mini for full EVM execution`,
		};
	}

	const maxGas = frame.gasRemaining - frame.gasRemaining / 64n;
	frame.gasRemaining -= maxGas;

	const result = host.create({
		caller: frame.address,
		value: opts.value,
		initCode,
		gasLimit: maxGas,
		depth: frame.callDepth + 1,
		...(opts.salt !== undefined ? { salt: opts.salt } : {}),
	});

	return finishCreateResult(frame, result, maxGas);
}

/**
 * Apply child CREATE/CREATE2 result to caller frame (discarding refunds/logs on failure).
 * @param {import("../Frame/FrameType.js").BrandedFrame} frame
 * @param {import("../InstructionHandlerType.js").CreateResult} result
 * @param {bigint} maxGas
 * @returns {import("../Frame/FrameType.js").EvmError | null}
 */
function finishCreateResult(frame, result, maxGas) {
	frame.returnData = result.output;
	const unusedGas = maxGas - result.gasUsed;
	if (unusedGas > 0n) {
		frame.gasRemaining += unusedGas;
	}
	if (result.success) {
		if (result.gasRefund > 0n) {
			frame.gasRefunds = (frame.gasRefunds ?? 0n) + result.gasRefund;
		}
		if (result.logs && result.logs.length > 0) {
			frame.logs = frame.logs ?? [];
			frame.logs.push(...result.logs);
		}
	}

	const created =
		result.success && result.address ? addressToBigint(result.address) : 0n;
	const pushErr = pushStack(frame, created);
	if (pushErr) return pushErr;
	frame.pc += 1;
	return null;
}
