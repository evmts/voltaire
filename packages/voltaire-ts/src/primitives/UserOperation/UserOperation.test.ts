import { describe, expect, test } from "vitest";
import * as EntryPoint from "../EntryPoint/index.js";
import * as UserOperation from "./index.js";

describe("UserOperation", () => {
	const mockUserOp = {
		sender: "0x742d35Cc6634C0532925a3b844Bc9e7595f251e3",
		nonce: 0n,
		initCode: "0x",
		callData: "0x",
		callGasLimit: 100000n,
		verificationGasLimit: 200000n,
		preVerificationGas: 50000n,
		maxFeePerGas: 1000000000n,
		maxPriorityFeePerGas: 1000000000n,
		paymasterAndData: "0x",
		signature: "0x",
	};

	test("creates UserOperation from params", () => {
		const userOp = UserOperation.from(mockUserOp);
		expect(userOp.sender).toBeInstanceOf(Uint8Array);
		expect(userOp.sender.length).toBe(20);
		expect(typeof userOp.nonce).toBe("bigint");
		expect(userOp.initCode).toBeInstanceOf(Uint8Array);
		expect(userOp.callData).toBeInstanceOf(Uint8Array);
		expect(typeof userOp.callGasLimit).toBe("bigint");
		expect(typeof userOp.verificationGasLimit).toBe("bigint");
		expect(typeof userOp.preVerificationGas).toBe("bigint");
		expect(typeof userOp.maxFeePerGas).toBe("bigint");
		expect(typeof userOp.maxPriorityFeePerGas).toBe("bigint");
		expect(userOp.paymasterAndData).toBeInstanceOf(Uint8Array);
		expect(userOp.signature).toBeInstanceOf(Uint8Array);
	});

	test("computes userOpHash matching ERC-4337 abi.encode(pack(userOp), entryPoint, chainId)", async () => {
		const { hash: keccak256 } = await import("../../crypto/Keccak256/hash.js");
		const userOp = UserOperation.from(mockUserOp);
		const computed = UserOperation.hash(userOp, EntryPoint.ENTRYPOINT_V06, 1);
		expect(computed).toBeInstanceOf(Uint8Array);
		expect(computed.length).toBe(32);

		// Independently verify 96-byte outer abi.encode (32B innerHash + 32B padded entryPoint + 32B chainId)
		const inner = new Uint8Array(320);
		inner.set(userOp.sender, 12);
		inner.set(keccak256(new Uint8Array(0)), 64);
		inner.set(keccak256(new Uint8Array(0)), 96);
		const view = new DataView(inner.buffer);
		view.setBigUint64(128 + 24, 100000n, false);
		view.setBigUint64(160 + 24, 200000n, false);
		view.setBigUint64(192 + 24, 50000n, false);
		view.setBigUint64(224 + 24, 1000000000n, false);
		view.setBigUint64(256 + 24, 1000000000n, false);
		inner.set(keccak256(new Uint8Array(0)), 288);
		const innerHash = keccak256(inner);

		const outer = new Uint8Array(96);
		outer.set(innerHash, 0);
		outer.set(EntryPoint.ENTRYPOINT_V06, 32 + 12);
		outer[95] = 1;
		expect(computed).toEqual(keccak256(outer));
	});

	test("packs UserOperation to PackedUserOperation", () => {
		const userOp = UserOperation.from(mockUserOp);
		const packed = UserOperation.pack(userOp);
		expect(packed.sender).toEqual(userOp.sender);
		expect(packed.nonce).toBe(userOp.nonce);
		expect(packed.accountGasLimits).toBeInstanceOf(Uint8Array);
		expect(packed.accountGasLimits.length).toBe(32);
		expect(packed.gasFees).toBeInstanceOf(Uint8Array);
		expect(packed.gasFees.length).toBe(32);
	});

	test("handles hex string inputs", () => {
		const userOp = UserOperation.from({
			...mockUserOp,
			initCode: "0x1234",
			callData: "0xabcd",
			paymasterAndData: "0xef01",
			signature: "0x9876",
		});
		expect(userOp.initCode).toEqual(new Uint8Array([0x12, 0x34]));
		expect(userOp.callData).toEqual(new Uint8Array([0xab, 0xcd]));
		expect(userOp.paymasterAndData).toEqual(new Uint8Array([0xef, 0x01]));
		expect(userOp.signature).toEqual(new Uint8Array([0x98, 0x76]));
	});
});
