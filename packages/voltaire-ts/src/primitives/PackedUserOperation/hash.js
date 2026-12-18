import { hash as keccak256 } from "../../crypto/Keccak256/hash.js";
import * as Address from "../Address/internal-index.js";
import * as Uint from "../Uint/index.js";

/**
 * Compute userOpHash for PackedUserOperation
 *
 * userOpHash = keccak256(abi.encode(packedUserOp, entryPoint, chainId))
 *
 * @param {import('./PackedUserOperationType.js').PackedUserOperationType} packedUserOp - Packed user operation
 * @param {import('../Address/AddressType.js').AddressType | string | number | bigint | Uint8Array} entryPoint - EntryPoint contract address
 * @param {bigint | number} chainId - Chain ID
 * @returns {Uint8Array} 32-byte hash for signing
 *
 * @example
 * ```typescript
 * const hash = PackedUserOperation.hash(packedUserOp, ENTRYPOINT_V07, 1n);
 * const signature = await account.signMessage(hash);
 * ```
 */
export function hash(packedUserOp, entryPoint, chainId) {
	const entryPointAddr = Address.from(entryPoint);
	const chainIdBytes = Uint.toBytes(Uint.from(chainId));

	// Pack all 8 PackedUserOperation v0.7 fields as 32-byte ABI words (256 bytes total)
	const packed = new Uint8Array(256);
	// sender (address = 20 bytes, left-padded to 32)
	packed.set(packedUserOp.sender, 12);
	// nonce (uint256)
	const nonceBytes = Uint.toBytes(packedUserOp.nonce);
	packed.set(nonceBytes, 64 - nonceBytes.length);
	// initCode hash
	packed.set(keccak256(packedUserOp.initCode), 64);
	// callData hash
	packed.set(keccak256(packedUserOp.callData), 96);
	// accountGasLimits (bytes32)
	packed.set(packedUserOp.accountGasLimits, 128);
	// preVerificationGas (uint256)
	const preVerGasBytes = Uint.toBytes(packedUserOp.preVerificationGas);
	packed.set(preVerGasBytes, 192 - preVerGasBytes.length);
	// gasFees (bytes32)
	packed.set(packedUserOp.gasFees, 192);
	// paymasterAndData hash
	packed.set(keccak256(packedUserOp.paymasterAndData), 224);

	// Hash the packed user operation
	const userOpHash = keccak256(packed);

	// ERC-4337 v0.7: keccak256(abi.encode(keccak256(pack(userOp)), entryPoint, chainId)) -> 96 bytes
	const finalPacked = new Uint8Array(96);
	finalPacked.set(userOpHash, 0);
	finalPacked.set(entryPointAddr, 32 + 12);
	finalPacked.set(chainIdBytes, 96 - chainIdBytes.length);

	return keccak256(finalPacked);
}
