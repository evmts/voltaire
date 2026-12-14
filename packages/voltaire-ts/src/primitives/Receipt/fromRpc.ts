import { getTransactionType } from "../../transaction/getTransactionType.js";
import { hexToBytes } from "../../transaction/hexToBytes.js";
import { fromHex as address } from "../Address/fromHex.js";
import { fromHex as blockHash } from "../BlockHash/fromHex.js";
import { from as blockNumber } from "../BlockNumber/from.js";
import { create as createLog } from "../EventLog/create.js";
import type { RpcLog } from "../EventLog/EventLogType.js";
import { fromHex as hash } from "../Hash/fromHex.js";
import { fromHex as transactionHash } from "../TransactionHash/fromHex.js";
import { from as transactionIndex } from "../TransactionIndex/from.js";
import { failed } from "../TransactionStatus/failed.js";
import { success } from "../TransactionStatus/success.js";
import { from as uint } from "../Uint/from.js";
import { InvalidReceiptError } from "./errors.js";
import { from } from "./from.js";
import type { ReceiptType } from "./ReceiptType.js";

export interface RpcReceipt {
	transactionHash: string;
	transactionIndex: string;
	blockHash: string;
	blockNumber: string;
	from: string;
	to: string | null;
	cumulativeGasUsed: string;
	gasUsed: string;
	contractAddress: string | null;
	logs: RpcLog[];
	logsBloom: string;
	status?: string;
	root?: string;
	effectiveGasPrice?: string;
	gasPrice?: string;
	type?: string;
	blobGasUsed?: string;
	blobGasPrice?: string;
}

function parseLog(log: RpcLog) {
	return createLog({
		address: address(log.address),
		topics: log.topics.map(hash),
		data: hexToBytes(log.data),
		blockNumber: log.blockNumber == null ? undefined : BigInt(log.blockNumber),
		blockHash: log.blockHash ? hash(log.blockHash) : undefined,
		transactionHash: log.transactionHash
			? hash(log.transactionHash)
			: undefined,
		transactionIndex:
			log.transactionIndex == null ? undefined : Number(log.transactionIndex),
		logIndex: log.logIndex == null ? undefined : Number(log.logIndex),
		removed: log.removed ?? false,
	});
}

function parseStatus(
	status: string | undefined,
	gasUsed: ReceiptType["gasUsed"],
) {
	if (status == null) return undefined;
	if (status === "0x1") return success(gasUsed);
	if (status === "0x0") return failed();
	throw new InvalidReceiptError("Unknown transaction status", {
		value: status,
	});
}

/** Convert an RPC receipt at the shared boundary for polling and streams. */
export function fromRpc(receipt: RpcReceipt): ReceiptType {
	const gasUsed = uint(receipt.gasUsed);
	return from({
		transactionHash: transactionHash(receipt.transactionHash),
		transactionIndex: transactionIndex(Number(receipt.transactionIndex)),
		blockHash: blockHash(receipt.blockHash),
		blockNumber: blockNumber(BigInt(receipt.blockNumber)),
		from: address(receipt.from),
		to: receipt.to ? address(receipt.to) : null,
		cumulativeGasUsed: uint(receipt.cumulativeGasUsed),
		gasUsed,
		contractAddress: receipt.contractAddress
			? address(receipt.contractAddress)
			: null,
		logs: receipt.logs.map(parseLog),
		logsBloom: hexToBytes(receipt.logsBloom),
		status: parseStatus(receipt.status, gasUsed),
		root: receipt.root ? hash(receipt.root) : undefined,
		effectiveGasPrice: uint(
			receipt.effectiveGasPrice ?? receipt.gasPrice ?? "0x0",
		),
		type: getTransactionType(receipt.type),
		blobGasUsed: receipt.blobGasUsed ? uint(receipt.blobGasUsed) : undefined,
		blobGasPrice: receipt.blobGasPrice ? uint(receipt.blobGasPrice) : undefined,
	});
}
