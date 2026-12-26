import { describe, expectTypeOf, it } from "vitest";
import type { toU256 } from "../Address/Address.wasm.js";
import type { Uint256Type } from "../Uint/Uint256Type.js";
import type { TransactionEIP1559 } from "./EIP1559/EIP1559.js";
import type { TransactionEIP1559Constructor } from "./EIP1559/TransactionEIP1559Constructor.js";
import type { BrandedTransactionEIP1559 } from "./EIP1559/TransactionEIP1559Type.js";
import type { TransactionEIP2930 } from "./EIP2930/EIP2930.js";
import type { TransactionEIP2930Constructor } from "./EIP2930/TransactionEIP2930Constructor.js";
import type { TransactionEIP2930Type } from "./EIP2930/TransactionEIP2930Type.js";
import type { TransactionEIP4844 } from "./EIP4844/TransactionEIP4844.js";
import type { TransactionEIP4844Constructor } from "./EIP4844/TransactionEIP4844Constructor.js";
import type { TransactionEIP4844Type } from "./EIP4844/TransactionEIP4844Type.js";
import type { TransactionEIP7702 } from "./EIP7702/TransactionEIP7702.js";
import type { TransactionEIP7702Constructor } from "./EIP7702/TransactionEIP7702Constructor.js";
import type { TransactionEIP7702Type } from "./EIP7702/TransactionEIP7702Type.js";
import type { TransactionLegacy } from "./Legacy/TransactionLegacy.js";
import type { TransactionLegacyConstructor } from "./Legacy/TransactionLegacyConstructor.js";
import type { TransactionLegacyType } from "./Legacy/TransactionLegacyType.js";

// Test the inferred JS signatures, not only the hand-written interfaces.
describe("transaction factory declarations", () => {
	it("EIP1559 takes the declared transaction fields", () => {
		expectTypeOf<typeof TransactionEIP1559>()
			.parameter(0)
			.toEqualTypeOf<Parameters<TransactionEIP1559Constructor>[0]>();
		expectTypeOf<
			typeof TransactionEIP1559
		>().returns.toEqualTypeOf<BrandedTransactionEIP1559>();
	});
	it("EIP2930 takes the declared transaction fields", () => {
		expectTypeOf<typeof TransactionEIP2930>()
			.parameter(0)
			.toEqualTypeOf<Parameters<TransactionEIP2930Constructor>[0]>();
		expectTypeOf<
			typeof TransactionEIP2930
		>().returns.toEqualTypeOf<TransactionEIP2930Type>();
	});
	it("EIP4844 takes the declared transaction fields", () => {
		expectTypeOf<typeof TransactionEIP4844>()
			.parameter(0)
			.toEqualTypeOf<Parameters<TransactionEIP4844Constructor>[0]>();
		expectTypeOf<
			typeof TransactionEIP4844
		>().returns.toEqualTypeOf<TransactionEIP4844Type>();
	});
	it("EIP7702 takes the declared transaction fields", () => {
		expectTypeOf<typeof TransactionEIP7702>()
			.parameter(0)
			.toEqualTypeOf<Parameters<TransactionEIP7702Constructor>[0]>();
		expectTypeOf<
			typeof TransactionEIP7702
		>().returns.toEqualTypeOf<TransactionEIP7702Type>();
	});
	it("Legacy takes the declared transaction fields", () => {
		expectTypeOf<typeof TransactionLegacy>()
			.parameter(0)
			.toEqualTypeOf<Parameters<TransactionLegacyConstructor>[0]>();
		expectTypeOf<
			typeof TransactionLegacy
		>().returns.toEqualTypeOf<TransactionLegacyType>();
	});

	it("accepts bytes in the blob transaction decoder", () => {
		expectTypeOf<typeof TransactionEIP4844.deserialize>()
			.parameter(0)
			.toEqualTypeOf<Uint8Array>();
	});

	it("retains the unsigned integer brand for WASM addresses", () => {
		expectTypeOf<typeof toU256>().returns.toEqualTypeOf<Uint256Type>();
	});
});
