import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import * as Address from "../Address/internal-index.js";
import * as Uint from "../Uint/index.js";

/**
 * Compute userOpHash for signing
 *
 * userOpHash = keccak256(abi.encode(userOp, entryPoint, chainId))
 *
 * @param {import('./UserOperationType.js').UserOperationType} userOp - User operation
 * @param {import('../Address/AddressType.js').AddressType | string | number | bigint | Uint8Array} entryPoint - EntryPoint contract address
 * @param {bigint | number} chainId - Chain ID
 * @returns {Uint8Array} 32-byte hash for signing
 *
 * @example
 * ```typescript
 * const hash = UserOperation.hash(userOp, ENTRYPOINT_V06, 1n);
 * const signature = await account.signMessage(hash);
 * ```
 */
export function hash(userOp, entryPoint, chainId) {
	const entryPointAddr = Address.from(entryPoint);
	const chainIdBytes = Uint.toBytes(Uint.from(chainId));

	// Pack all 10 UserOperation v0.6 fields as 32-byte ABI words (320 bytes total)
	const packed = new Uint8Array(320);
	// sender (address = 20 bytes, left-padded to 32)
	packed.set(userOp.sender, 12);
	// nonce (uint256)
	const nonceBytes = Uint.toBytes(userOp.nonce);
	packed.set(nonceBytes, 64 - nonceBytes.length);
	// initCode hash
	packed.set(keccak256(userOp.initCode), 64);
	// callData hash
	packed.set(keccak256(userOp.callData), 96);
	// callGasLimit
	const callGasBytes = Uint.toBytes(userOp.callGasLimit);
	packed.set(callGasBytes, 160 - callGasBytes.length);
	// verificationGasLimit
	const verGasBytes = Uint.toBytes(userOp.verificationGasLimit);
	packed.set(verGasBytes, 192 - verGasBytes.length);
	// preVerificationGas
	const preVerGasBytes = Uint.toBytes(userOp.preVerificationGas);
	packed.set(preVerGasBytes, 224 - preVerGasBytes.length);
	// maxFeePerGas
	const maxFeeBytes = Uint.toBytes(userOp.maxFeePerGas);
	packed.set(maxFeeBytes, 256 - maxFeeBytes.length);
	// maxPriorityFeePerGas
	const maxPrioBytes = Uint.toBytes(userOp.maxPriorityFeePerGas);
	packed.set(maxPrioBytes, 288 - maxPrioBytes.length);
	// paymasterAndData hash
	packed.set(keccak256(userOp.paymasterAndData), 288);

	// Hash the packed user operation
	const userOpHash = keccak256(packed);

	// ERC-4337: keccak256(abi.encode(keccak256(pack(userOp)), entryPoint, chainId)) -> 96 bytes
	const finalPacked = new Uint8Array(96);
	finalPacked.set(userOpHash, 0);
	finalPacked.set(entryPointAddr, 32 + 12);
	finalPacked.set(chainIdBytes, 96 - chainIdBytes.length);

	return keccak256(finalPacked);
}
