/**
 * JSON-RPC method handlers
 *
 * Dispatches RPC methods to StateManager and Blockchain operations
 */

import type { Block } from "../blockchain/Blockchain/index.js";
import type { AddressType } from "../primitives/Address/AddressType.js";
import { Address } from "../primitives/Address/index.js";
import { encodeHexDigits } from "../primitives/Hex/encodeHexDigits.js";
import type { RpcHandler } from "./types.js";
import { JsonRpcErrorCode } from "./types.js";

/**
 * Handler dependencies (injected via constructor)
 */
export interface HandlerDependencies {
	// State operations
	getBalance: (address: AddressType) => Promise<bigint> | bigint;
	getNonce: (address: AddressType) => Promise<bigint> | bigint;
	getCode: (address: AddressType) => Promise<Uint8Array> | Uint8Array;
	getStorage: (address: AddressType, slot: bigint) => Promise<bigint> | bigint;

	// Block operations
	getBlockByNumber: (number: bigint) => Promise<Block | null> | (Block | null);
	getBlockByHash: (hash: string) => Promise<Block | null> | (Block | null);
	getHeadBlockNumber: () => Promise<bigint> | bigint;
}

function invalidParams(message: string): never {
	throw {
		code: JsonRpcErrorCode.INVALID_PARAMS,
		message,
	};
}

function requireArrayParams(
	params: unknown[] | Record<string, unknown>,
): unknown[] {
	if (!Array.isArray(params)) {
		invalidParams("Positional array params required");
	}
	return params;
}

function parseAddressParam(value: unknown): AddressType {
	if (typeof value !== "string") {
		invalidParams("Invalid address parameter");
	}
	try {
		return Address(value) as AddressType;
	} catch {
		invalidParams(`Invalid address parameter: ${value}`);
	}
}

function parseQuantityParam(value: unknown, name: string): bigint {
	if (typeof value !== "string" || !/^0x[0-9a-fA-F]+$/.test(value)) {
		invalidParams(`Invalid ${name} parameter`);
	}
	return BigInt(value);
}

async function resolveBlockNumber(
	tag: unknown,
	deps: HandlerDependencies,
): Promise<bigint> {
	if (typeof tag !== "string") {
		invalidParams("Invalid block number or tag");
	}
	if (
		tag === "latest" ||
		tag === "pending" ||
		tag === "safe" ||
		tag === "finalized"
	) {
		return await deps.getHeadBlockNumber();
	}
	if (tag === "earliest") {
		return 0n;
	}
	return parseQuantityParam(tag, "block number");
}

async function handleBlockMethod(
	method: string,
	params: unknown[],
	deps: HandlerDependencies,
): Promise<unknown> {
	if (method === "eth_blockNumber") {
		const blockNumber = await deps.getHeadBlockNumber();
		return `0x${blockNumber.toString(16)}`;
	}
	if (method === "eth_getBlockByNumber") {
		const blockNumber = await resolveBlockNumber(params[0], deps);
		const fullTx = typeof params[1] === "boolean" ? params[1] : false;
		const block = await deps.getBlockByNumber(blockNumber);
		return block ? formatBlock(block, fullTx) : null;
	}
	const blockHash = params[0];
	if (typeof blockHash !== "string" || !/^0x[0-9a-fA-F]{64}$/.test(blockHash)) {
		invalidParams("Invalid block hash parameter");
	}
	const fullTx = typeof params[1] === "boolean" ? params[1] : false;
	const block = await deps.getBlockByHash(blockHash);
	return block ? formatBlock(block, fullTx) : null;
}

/**
 * Create RPC handler with dependency injection
 *
 * @param deps - Handler dependencies (StateManager + Blockchain operations)
 * @returns RPC handler
 */
export function createRpcHandler(deps: HandlerDependencies): RpcHandler {
	return {
		async handle(
			method: string,
			rawParams: unknown[] | Record<string, unknown>,
		): Promise<unknown> {
			const params = requireArrayParams(rawParams);

			switch (method) {
				case "eth_getBalance": {
					const address = parseAddressParam(params[0]);
					const balance = await deps.getBalance(address);
					return `0x${balance.toString(16)}`;
				}
				case "eth_getTransactionCount": {
					const address = parseAddressParam(params[0]);
					const nonce = await deps.getNonce(address);
					return `0x${nonce.toString(16)}`;
				}
				case "eth_getCode": {
					const address = parseAddressParam(params[0]);
					const code = await deps.getCode(address);
					return `0x${encodeHexDigits(code)}`;
				}
				case "eth_getStorageAt": {
					const address = parseAddressParam(params[0]);
					const slot = parseQuantityParam(params[1], "storage slot");
					const value = await deps.getStorage(address, slot);
					return `0x${value.toString(16).padStart(64, "0")}`;
				}
				case "eth_blockNumber":
				case "eth_getBlockByNumber":
				case "eth_getBlockByHash":
					return handleBlockMethod(method, params, deps);
				default:
					throw {
						code: JsonRpcErrorCode.METHOD_NOT_FOUND,
						message: `Method not found: ${method}`,
					};
			}
		},
	};
}

/**
 * Format block for JSON-RPC response
 */
function formatBlock(
	block: Block,
	_fullTransactions = false,
): Record<string, unknown> {
	return {
		number: `0x${block.number.toString(16)}`,
		hash: block.hash,
		parentHash: block.parentHash,
		timestamp: `0x${block.timestamp.toString(16)}`,
		gasLimit: `0x${block.gasLimit.toString(16)}`,
		gasUsed: `0x${block.gasUsed.toString(16)}`,
		baseFeePerGas:
			block.baseFeePerGas !== undefined
				? `0x${block.baseFeePerGas.toString(16)}`
				: undefined,
		miner: block.beneficiary,
		difficulty: `0x${block.difficulty.toString(16)}`,
		totalDifficulty:
			block.totalDifficulty !== undefined
				? `0x${block.totalDifficulty.toString(16)}`
				: "0x0",
		extraData: block.extraData,
		nonce: `0x${block.nonce.toString(16).padStart(16, "0")}`,
		mixHash: block.mixHash,
		sha3Uncles: block.ommersHash,
		logsBloom: block.logsBloom,
		transactionsRoot: block.transactionsRoot,
		stateRoot: block.stateRoot,
		receiptsRoot: block.receiptsRoot,
		transactions: [],
		uncles: [],
		withdrawals: block.withdrawals,
		withdrawalsRoot: block.withdrawalsRoot,
		blobGasUsed:
			block.blobGasUsed !== undefined
				? `0x${block.blobGasUsed.toString(16)}`
				: undefined,
		excessBlobGas:
			block.excessBlobGas !== undefined
				? `0x${block.excessBlobGas.toString(16)}`
				: undefined,
		parentBeaconBlockRoot: block.parentBeaconBlockRoot,
	};
}
