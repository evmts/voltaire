import type { AddressType } from "../primitives/Address/AddressType.js";
import type { Uint256Type } from "../primitives/Uint/Uint256Type.js";
import {
	assertEventTopic,
	decodeAbiString,
	decodeAddressWord,
	decodeBoolWord,
	decodeUint256Word,
	encodeAddressWord,
	encodeUint256Word,
} from "./abiHelpers.js";

/**
 * ERC-20 Token Standard
 * Ethereum Improvement Proposal 20 (EIP-20)
 *
 * Standard interface for fungible tokens on Ethereum.
 */

/**
 * ERC-20 function selectors
 * First 4 bytes of keccak256 hash of function signature
 */
export const SELECTORS = {
	/** totalSupply() */
	totalSupply: "0x18160ddd",
	/** balanceOf(address) */
	balanceOf: "0x70a08231",
	/** transfer(address,uint256) */
	transfer: "0xa9059cbb",
	/** transferFrom(address,address,uint256) */
	transferFrom: "0x23b872dd",
	/** approve(address,uint256) */
	approve: "0x095ea7b3",
	/** allowance(address,address) */
	allowance: "0xdd62ed3e",
	/** name() */
	name: "0x06fdde03",
	/** symbol() */
	symbol: "0x95d89b41",
	/** decimals() */
	decimals: "0x313ce567",
	// EIP-2612 Permit extension
	/** permit(address,address,uint256,uint256,uint8,bytes32,bytes32) */
	permit: "0xd505accf",
	/** nonces(address) */
	nonces: "0x7ecebe00",
	/** DOMAIN_SEPARATOR() */
	DOMAIN_SEPARATOR: "0x3644e515",
} as const;

/**
 * ERC-20 event signatures
 * keccak256 hash of event signature
 */
export const EVENTS = {
	/** Transfer(address indexed from, address indexed to, uint256 value) */
	Transfer:
		"0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef",
	/** Approval(address indexed owner, address indexed spender, uint256 value) */
	Approval:
		"0x8c5be1e5ebec7d5bd14f71427d1e84f3dd0314c0f7b2291e5b200ac8c7c3b925",
} as const;

/**
 * Encode transfer(address,uint256) calldata
 */
export function encodeTransfer(to: AddressType, amount: Uint256Type): string {
	return `${SELECTORS.transfer}${encodeAddressWord(to)}${encodeUint256Word(amount)}`;
}

/**
 * Encode approve(address,uint256) calldata
 */
export function encodeApprove(
	spender: AddressType,
	amount: Uint256Type,
): string {
	return `${SELECTORS.approve}${encodeAddressWord(spender)}${encodeUint256Word(amount)}`;
}

/**
 * Encode transferFrom(address,address,uint256) calldata
 */
export function encodeTransferFrom(
	from: AddressType,
	to: AddressType,
	amount: Uint256Type,
): string {
	return `${SELECTORS.transferFrom}${encodeAddressWord(from)}${encodeAddressWord(to)}${encodeUint256Word(amount)}`;
}

/**
 * Encode balanceOf(address) calldata
 */
export function encodeBalanceOf(account: AddressType): string {
	return `${SELECTORS.balanceOf}${encodeAddressWord(account)}`;
}

/**
 * Encode allowance(address,address) calldata
 */
export function encodeAllowance(
	owner: AddressType,
	spender: AddressType,
): string {
	return `${SELECTORS.allowance}${encodeAddressWord(owner)}${encodeAddressWord(spender)}`;
}

/**
 * Encode name() calldata
 */
export function encodeName(): string {
	return SELECTORS.name;
}

/**
 * Encode symbol() calldata
 */
export function encodeSymbol(): string {
	return SELECTORS.symbol;
}

/**
 * Encode decimals() calldata
 */
export function encodeDecimals(): string {
	return SELECTORS.decimals;
}

/**
 * Encode totalSupply() calldata
 */
export function encodeTotalSupply(): string {
	return SELECTORS.totalSupply;
}

/**
 * Decode decimals return value (uint8)
 */
export function decodeDecimals(data: string): number {
	const value = decodeUint256Word(data, "decimals");
	if (value > 255n) {
		throw new Error(
			`Invalid decimals value: expected uint8 (0..255), got ${value}`,
		);
	}
	return Number(value);
}

/**
 * Decode Transfer event log
 */
export function decodeTransferEvent(log: { topics: string[]; data: string }): {
	from: string;
	to: string;
	value: Uint256Type;
} {
	assertEventTopic(log.topics[0], EVENTS.Transfer, "Not a Transfer event");

	// Topics: [event_sig, from, to]
	const fromTopic = log.topics[1];
	const toTopic = log.topics[2];
	if (!fromTopic || !toTopic) {
		throw new Error("Missing Transfer event topics");
	}
	const from = decodeAddressWord(fromTopic, "Transfer.from");
	const to = decodeAddressWord(toTopic, "Transfer.to");
	const value = decodeUint256Word(log.data, "Transfer.value");

	return { from, to, value };
}

/**
 * Decode Approval event log
 */
export function decodeApprovalEvent(log: { topics: string[]; data: string }): {
	owner: string;
	spender: string;
	value: Uint256Type;
} {
	assertEventTopic(log.topics[0], EVENTS.Approval, "Not an Approval event");

	// Topics: [event_sig, owner, spender]
	const ownerTopic = log.topics[1];
	const spenderTopic = log.topics[2];
	if (!ownerTopic || !spenderTopic) {
		throw new Error("Missing Approval event topics");
	}
	const owner = decodeAddressWord(ownerTopic, "Approval.owner");
	const spender = decodeAddressWord(spenderTopic, "Approval.spender");
	const value = decodeUint256Word(log.data, "Approval.value");

	return { owner, spender, value };
}

/**
 * Decode uint256 return value
 */
export function decodeUint256(data: string): Uint256Type {
	return decodeUint256Word(data, "uint256");
}

/**
 * Decode address return value
 */
export function decodeAddress(data: string): string {
	return decodeAddressWord(data, "address");
}

/**
 * Decode bool return value
 */
export function decodeBool(data: string): boolean {
	return decodeBoolWord(data, "bool");
}

/**
 * Decode string return value
 */
export function decodeString(data: string): string {
	return decodeAbiString(data);
}

/**
 * Decode totalSupply() return value (uint256)
 */
export function decodeTotalSupplyResult(data: string): Uint256Type {
	return decodeUint256(data);
}

/**
 * Decode name() return value (string)
 */
export function decodeNameResult(data: string): string {
	return decodeString(data);
}

/**
 * Decode symbol() return value (string)
 */
export function decodeSymbolResult(data: string): string {
	return decodeString(data);
}

/**
 * Decode decimals() return value (uint8)
 */
export function decodeDecimalsResult(data: string): number {
	return decodeDecimals(data);
}
